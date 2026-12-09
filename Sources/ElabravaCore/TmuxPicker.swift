import Foundation

/// ⌘T with `[tmux] tabs`: one searchable list, in the command palette's
/// view, of the running sessions, tmuxp's layouts, ssh's hosts and a plain
/// shell. A query that names no running session also offers to make it.
public enum TmuxPicker {
    /// What a line opens.
    public enum Target: Sendable, Equatable {
        case session(String)
        case layout(path: String)
        case host(String)
        case shell
    }

    /// The kinds, as the right side of each line names them.
    static let sessionKind = "Session"
    static let layoutKind = "tmuxp"
    static let hostKind = "ssh"

    /// Every line for an empty query, in this order: the sessions, the
    /// layouts (this Mac's first, marked), the hosts, then the shell, each
    /// with its icon and colour (`Style`).
    public static func items(
        sessions: [String], layouts: [TmuxLayouts.Layout], hosts: [SSHHosts.Host], style: Style = Style()
    ) -> [PaletteItem] {
        let running = Set(sessions)
        let sessionItems = sessions.map { name in
            let look = style.look(.session, [name], subject: TabColors.Subject(session: name), default: sessionLook)
            return PaletteItem(
                id: "session:\(name)", title: name, detail: "attach", shortcut: sessionKind, icon: look.icon, tint: look.tint)
        }
        let layoutItems = (layouts.filter(\.forHost) + layouts.filter { !$0.forHost }).map { layout in
            let session = layout.session ?? ""
            var detail = session.isEmpty ? "" : running.contains(session) ? "\(session), attach" : session
            if layout.forHost { detail = detail.isEmpty ? hostDetail : "\(hostDetail), \(detail)" }
            let look = style.look(
                .layout, [layout.name] + (session.isEmpty ? [] : [session]),
                subject: session.isEmpty ? nil : TabColors.Subject(session: session),
                default: layout.forHost ? hostLayoutLook : layoutLook)
            return PaletteItem(
                id: "layout:\(layout.path)", title: layout.name, detail: detail, shortcut: layoutKind,
                keywords: session.isEmpty ? [] : [session], icon: look.icon, tint: look.tint)
        }
        let hostItems = hosts.map { host in
            let look = style.look(
                .host, [host.name] + host.aliases, subject: TabColors.Subject(hosts: [host.name]), default: hostLook)
            return PaletteItem(
                id: "host:\(host.name)", title: host.name, shortcut: hostKind, keywords: host.aliases, icon: look.icon,
                tint: look.tint)
        }
        let shellLook = style.look(.shell, ["shell"], subject: nil, default: shellLook)
        let shell = PaletteItem(
            id: "shell", title: "Shell Tab", detail: "no tmux", keywords: ["New Tab", "Plain Shell"], icon: shellLook.icon,
            tint: shellLook.tint)
        return sessionItems + layoutItems + hostItems + [shell]
    }

    /// The detail of this Mac's layout.
    static let hostDetail = "this Mac"

    /// The lines `query` finds, ranked as the command palette's; a query
    /// that is not the name of a running session adds a line that makes
    /// that session, last, or alone when nothing else matches.
    public static func rank(_ items: [PaletteItem], query: String, recent: [String]) -> [Palette.Row] {
        let rows = Palette.rank(items, query: query, recent: recent)
        let name = query.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !items.contains(where: { $0.id == "session:\(name)" }) else { return rows }
        let make = PaletteItem(
            id: "session:\(name)", title: "New Session “\(name)”", shortcut: sessionKind, icon: newSessionLook.icon,
            tint: newSessionLook.tint)
        return rows + [Palette.Row(item: make, score: 0, titleMatches: [], detailMatches: [])]
    }

    /// What the line with `id` opens; nil for an id no line has.
    public static func target(_ id: String) -> Target? {
        if id == "shell" { return .shell }
        let (kind, rest) = (id.prefix { $0 != ":" }, id.drop { $0 != ":" }.dropFirst())
        guard !rest.isEmpty else { return nil }
        switch kind {
        case "session": return .session(String(rest))
        case "layout": return .layout(path: String(rest))
        case "host": return .host(String(rest))
        default: return nil
        }
    }
}
