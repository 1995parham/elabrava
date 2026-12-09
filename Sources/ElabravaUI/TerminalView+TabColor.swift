import AppKit
import ElabravaCore

/// What a tab's colour (`[tab_colors]`) looks at that the terminal does not
/// know, the colour `ctl color` chose, and what shows the colour.
struct TabColorState {
    /// The tmux session the tab's client shows; the app sets it when it
    /// opens the tab and when tmux answers its look.
    var session: String?
    /// The ssh host ⌘T opened the tab for.
    var host: String?
    /// The colour `ctl color` chose; it goes over the rules.
    var chosen: TabColors.Color?
    /// The colour that shows; nil for none.
    var shown: RGB?
    /// The square in the title (`[tab_colors] style`); nil for none.
    var mark: String?
    var strip: TabColorStrip?
}

/// A tab's colour: picked from the rules each time what they look at
/// changes (the title, the folder, the command, the session, the
/// settings), shown as a strip under the tab bar and as a square before
/// the title.
extension TerminalView {
    /// From `init`: a program's own colour (OSC 6), and the folder.
    func connectTabColor() {
        terminal.onTabColor = { [weak self] _ in self?.tabColorChanged() }
        terminal.onFolder = { [weak self] _ in self?.tabColorChanged() }
    }

    /// What the rules look at in this tab.
    var tabColorSubject: TabColors.Subject {
        var hosts = [tabColor.host, shellFolder?.host].compactMap(\.self)
        if let command = commands.command, let host = SSHHosts.destination(ofCommand: command) { hosts.append(host) }
        return TabColors.Subject(session: tabColor.session, hosts: hosts, folder: folder, title: baseTitle)
    }

    /// Picks the colour again; the caller shows the title and the icon
    /// again.
    func updateTabColor() {
        let options = settings.tabColors
        let color = TabColors.color(
            options, subject: tabColorSubject, chosen: tabColor.chosen, program: terminal.tabColor, theme: settings.theme,
            home: FileManager.default.homeDirectoryForCurrentUser.path)
        tabColor.shown = color
        let strip = options.style.showsStrip ? color : nil
        if strip != nil, tabColor.strip == nil {
            let view = TabColorStrip()
            addSubview(view)
            tabColor.strip = view
        }
        tabColor.strip?.color = strip
        placeProgress()
        tabColor.mark = options.style.showsTitle ? color.map(TabColors.mark(for:)) : nil
    }

    /// Something the rules look at changed: the title's square and the
    /// tab's icon follow.
    func tabColorChanged() {
        updateTabColor()
        showTitle()
    }

    /// The tab's icon: its look (a host, its tmux session or a shell, by
    /// `[tmux] picker`, in the tab's colour) with the program status and
    /// the progress over it.
    var tabIcon: TabIcon {
        let subject: TabIcon.Subject =
            if let host = tabColor.host ?? tabColorSubject.hosts.first {
                .host(host)
            } else if let session = tabColor.session {
                .session(session)
            } else {
                .shell
            }
        let look = TabIcon.look(
            of: subject, rules: settings.tmuxTabs.picker, color: tabColor.shown, theme: settings.theme)
        return TabIcon.icon(look, agent: status.agent.current, progress: status.progress.report, theme: settings.theme)
    }

    /// `ctl color`: the tab's colour over the rules, or nil to give it back
    /// to them.
    func choose(_ color: TabColors.Color?) {
        tabColor.chosen = color
        tabColorChanged()
    }

    /// The tmux session the tab's client shows, from the app.
    func showsSession(_ session: String?) {
        guard session != tabColor.session else { return }
        tabColor.session = session
        tabColorChanged()
    }
}

/// The tab's colour as a thin line along the top of its terminal, under
/// the tab bar, with the progress strip below it. It takes no clicks.
@MainActor
final class TabColorStrip: NSView {
    static let height: CGFloat = 3

    var color: RGB? {
        didSet {
            guard color != oldValue else { return }
            isHidden = color == nil
            needsDisplay = true
        }
    }

    init() {
        super.init(frame: .zero)
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let color else { return }
        NSColor(color).setFill()
        bounds.fill()
    }
}
