import Foundation

/// Which tmux panes a server's clients show, for a pane's program status
/// notice (`docs/specs/program-status.md`, What each app does, 2): with
/// `[tmux] tabs` every pane of a session is in one tab, so an agent in a
/// window behind gets its notice though its tab is in front.
public struct TmuxPaneSight: Sendable, Equatable {
    /// A pane in one session, and whether that session's client shows it.
    struct Place: Sendable, Equatable {
        var pane: String
        var session: String
        var shown: Bool
    }

    private var places: [Place]

    /// How long tmux may take to answer; with no answer by then the tab's
    /// rule decides.
    public static let limit: TimeInterval = 1

    static let format = ["#{pane_id}", "#{session_name}", "#{window_active}", "#{window_zoomed_flag}", "#{pane_active}"]
        .joined(separator: TmuxBindings.separator)

    /// The tmux command that lists every pane with what decides its sight.
    public static let arguments = ["list-panes", "-a", "-F", format]

    /// The lines of `list-panes -a -F` with the pane, its session, whether
    /// its window is the session's current one, whether that window is
    /// zoomed and whether the pane is its window's active one. A line with
    /// too few fields, a pane that is not `%…` or a flag that is not 0 or 1
    /// is left out.
    public init(lines: [String]) {
        places = lines.compactMap { line in
            let parts = line.components(separatedBy: TmuxBindings.separator)
            guard parts.count == 5, parts[0].hasPrefix("%"), let current = Self.flag(parts[2]),
                let zoomed = Self.flag(parts[3]), let active = Self.flag(parts[4])
            else { return nil }
            return Place(pane: parts[0], session: parts[1], shown: current && (!zoomed || active))
        }
    }

    private static func flag(_ text: String) -> Bool? {
        switch text {
        case "1": true
        case "0": false
        default: nil
        }
    }

    /// Whether the client of `session` shows `pane`: its window is the
    /// session's current one and, when zoomed, the pane is the active one.
    /// With no session, or a pane listed in other sessions only, whether
    /// any session that lists it shows it. A pane tmux does not list is
    /// not shown.
    public func shows(_ pane: String, session: String?) -> Bool {
        let listed = places.filter { $0.pane == pane }
        let own = listed.filter { $0.session == session }
        return (own.isEmpty ? listed : own).contains { $0.shown }
    }

    /// Whether the person sees a record's place: the tab in front and, for
    /// a pane's record, the pane shown by the tab's client. With no answer
    /// from tmux (`sight` nil) the tab's rule decides.
    public static func sees(tab inFront: Bool, pane: String?, sight: TmuxPaneSight?, session: String?) -> Bool {
        guard inFront, let pane, let sight else { return inFront }
        return sight.shows(pane, session: session)
    }

    /// The panes of the default server here (or of the `-L` server); nil
    /// when tmux fails or does not answer within `limit`.
    public static func ask(tmux: String, environment: [String: String], server: String? = nil) -> TmuxPaneSight? {
        TmuxTabs.lines(tmux: tmux, arguments, environment: environment, server: server, timeout: limit)
            .map(TmuxPaneSight.init(lines:))
    }

    /// The panes of `host`'s default server, over the connection its tab
    /// shares (`RemoteTmux`); nil as for `ask(tmux:…)`.
    public static func ask(
        host: String, controlPath: String, ssh: String = "/usr/bin/ssh", environment: [String: String]
    ) -> TmuxPaneSight? {
        TmuxTabs.lines(
            running: ssh, RemoteTmux.arguments(host: host, controlPath: controlPath, tmux: arguments),
            environment: environment, timeout: limit
        ).map(TmuxPaneSight.init(lines:))
    }
}

/// The last sight of each tmux server, so a report decides at once while an
/// answer is fresh, and one question to a server at a time otherwise. A
/// server is nil for the default server here, else a host's name.
@MainActor
public final class TmuxPaneSights {
    /// Asks `server` for its panes off the main thread and gives the answer
    /// back on the main actor, nil when tmux did not answer.
    public typealias Ask = (
        _ server: String?, _ answer: @escaping @Sendable @MainActor (TmuxPaneSight?) -> Void
    ) -> Void

    /// How long an answer is used after it came.
    public static let fresh: TimeInterval = 1

    private let ask: Ask
    private let now: () -> TimeInterval
    private var answers: [String?: (at: TimeInterval, sight: TmuxPaneSight)] = [:]
    private var waiting: [String?: [@MainActor (TmuxPaneSight?) -> Void]] = [:]

    public init(now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }, ask: @escaping Ask) {
        self.ask = ask
        self.now = now
    }

    /// The default server through the first tmux the app finds, and a
    /// host's through the connection its tab shares; none when there is no
    /// tmux or no shared connection (a test copy).
    public convenience init(environment: [String: String]) {
        let controlPath = RemoteTmux.controlFolder(environment: environment).map(RemoteTmux.controlPath)
        self.init { server, answer in
            Task.detached(priority: .userInitiated) {
                let sight: TmuxPaneSight? =
                    if let server {
                        controlPath.flatMap {
                            TmuxPaneSight.ask(host: server, controlPath: $0, environment: environment)
                        }
                    } else {
                        TmuxTabs.program(environment: environment).flatMap {
                            TmuxPaneSight.ask(tmux: $0, environment: environment)
                        }
                    }
                await answer(sight)
            }
        }
    }

    /// The last answer of `server` while it is fresh; nil otherwise.
    public func sight(server: String?) -> TmuxPaneSight? {
        guard let answer = answers[server], now() - answer.at < Self.fresh, now() >= answer.at else { return nil }
        return answer.sight
    }

    /// The sight of `server`: at once while an answer is fresh, else when
    /// tmux answers, nil when it did not. A look while a question is out
    /// waits for that question's answer.
    public func look(server: String?, then: @escaping @MainActor (TmuxPaneSight?) -> Void) {
        if let sight = sight(server: server) { return then(sight) }
        if waiting[server] != nil {
            waiting[server]!.append(then)
            return
        }
        waiting[server] = [then]
        ask(server) { [weak self] sight in
            guard let self else { return }
            if let sight { answers[server] = (now(), sight) } else { answers[server] = nil }
            let callbacks = waiting.removeValue(forKey: server) ?? []
            for callback in callbacks { callback(sight) }
        }
    }
}
