import Foundation

/// What Elabrava knows of the tmux session a tab attached to in control
/// mode, and what it does about each message: a pure state machine. The
/// view feeds it the messages of `TmuxStream`, the sizes and the keys, and
/// carries out the effects it gives back (sends a command, opens or closes
/// a tab, draws a pane).
///
/// Every command this client writes gets exactly one reply with flags 1,
/// in the order written, so those replies are matched to a queue of what
/// each command was for. A reply with flags 0 answers a command tmux ran
/// itself (the one that started control mode, the rest of its command
/// list, a hook); only its error is said.
///
/// Commands go to tmux only while the client is attached: from
/// `%session-changed` until the detach is asked for or control mode ends.
/// Before, a failed attach would leave them to the shell that ran tmux;
/// after, the shell has the pty again. The size asked for before is sent
/// at the attach.
///
/// A pane's terminal starts from its cursor and modes, then a capture of
/// its history and its screen. Its output before the screen's capture is in
/// the capture, so it is dropped.
public struct TmuxSession: Sendable {
    public enum Effect: Equatable, Sendable {
        /// A command line for tmux.
        case send(String)
        /// A new tab for `window`, after the tab of the window `after`
        /// (nil: before every other tmux tab).
        case open(TmuxWindow, after: Int?)
        case close(window: Int)
        case rename(window: Int, name: String)
        /// The window's panes moved or changed size; panes that are no
        /// longer in it are gone.
        case layout(window: Int, TmuxLayout)
        /// Bytes for a new terminal of the pane: its captured screen.
        case screen(pane: Int, Data)
        /// Bytes for the pane's terminal.
        case output(pane: Int, Data)
        case activePane(window: Int, pane: Int)
        case activeWindow(Int)
        /// The session the client is attached to now.
        case session(name: String)
        /// A command failed; tmux's words.
        case error(String)
        /// Control mode ends, with tmux's reason.
        case exit(reason: String?)
    }

    /// What a command's reply is for.
    enum Pending: Equatable, Sendable {
        /// The command that started control mode, or one whose reply is not read.
        case ignored
        case windows
        case info(pane: Int)
        case history(pane: Int)
        case screen(pane: Int)
    }

    /// Where a pane's terminal is.
    enum Sync: Equatable, Sendable {
        /// Its capture is asked for, and output is dropped: its cursor and
        /// modes, then its history, came so far.
        case waiting(TmuxPaneInfo?, history: [Data])
        case live
    }

    /// The session's windows by id.
    public private(set) var windows: [Int: TmuxWindow] = [:]
    public private(set) var sessionID: Int?
    public private(set) var sessionName: String?
    /// The size this client asked for last.
    public private(set) var size: (columns: Int, rows: Int)?
    var pending: [Pending] = []
    /// From `%session-changed` until the detach or the end: commands go to tmux.
    public private(set) var attached = false
    /// The detach was asked for, or control mode ended: no command goes out again.
    public private(set) var leaving = false
    var panes: [Int: Sync] = [:]

    public init() {}

    /// The windows from left to right, by their index.
    public var ordered: [TmuxWindow] { windows.values.sorted { $0.index < $1.index } }

    /// The window that holds `pane`.
    public func window(of pane: Int) -> Int? {
        windows.values.first { window in window.layout.panes.contains { $0.pane == pane } }?.id
    }

    // MARK: From the view

    /// The client's size, sent when it changes.
    public mutating func resize(columns: Int, rows: Int) -> [Effect] {
        let columns = max(columns, 1)
        let rows = max(rows, 1)
        if let size, size.columns == columns, size.rows == rows { return [] }
        size = (columns, rows)
        return send(TmuxCommand.size(columns: columns, rows: rows))
    }

    /// The client detaches; nothing is sent after it. Before the attach
    /// there is nothing to detach.
    public mutating func detach() -> [Effect] {
        guard attached else { return [] }
        let effects = send(TmuxCommand.detach)
        leaving = true
        return effects
    }

    /// Control mode ended (`%exit`, or the stream stopped): the pty is the
    /// shell's again.
    public mutating func end() {
        leaving = true
    }

    /// Bytes typed into a pane.
    public mutating func input(_ bytes: Data, pane: Int) -> [Effect] {
        TmuxCommand.sendKeys(bytes, pane: pane).flatMap { send($0) }
    }

    /// Any other command, whose reply is not read but whose error is said.
    public mutating func command(_ line: String) -> [Effect] { send(line) }

    // MARK: From tmux

    public mutating func receive(_ message: TmuxMessage) -> [Effect] {
        switch message {
        case .reply(let reply):
            let what = reply.client && !pending.isEmpty ? pending.removeFirst() : .ignored
            return answer(reply, for: what)
        case .output(let pane, let data):
            return output(data, pane: pane)
        case .pause(let pane):
            // Output was dropped: the pane starts again from a capture.
            guard panes[pane] != nil else { return [] }
            return send(TmuxCommand.resume(pane)) + sync(pane)
        case .sessionChanged(let id, let name):
            let closed = windows.keys.sorted().map { Effect.close(window: $0) }
            windows = [:]
            panes = [:]
            sessionID = id
            sessionName = name
            let first = !attached
            attached = true
            let size = first ? self.size.map { send(TmuxCommand.size(columns: $0.columns, rows: $0.rows)) } ?? [] : []
            return closed + [.session(name: name)] + size + send(TmuxCommand.listWindows, for: .windows)
        case .sessionRenamed(let name):
            sessionName = name
            return [.session(name: name)]
        case .windowAdd:
            return send(TmuxCommand.listWindows, for: .windows)
        case .windowClose(let id), .unlinkedWindowClose(let id):
            return remove(id)
        case .windowRenamed(let id, let name):
            guard windows[id] != nil else { return [] }
            windows[id]?.name = name
            return [.rename(window: id, name: name)]
        case .layoutChange(let id, let layout?, _, _):
            guard windows[id] != nil else { return [] }
            return relayout(id, layout)
        case .windowPaneChanged(let window, let pane):
            return windows[window] == nil ? [] : [.activePane(window: window, pane: pane)]
        case .sessionWindowChanged(let session, let window):
            return session == sessionID && windows[window] != nil ? [.activeWindow(window)] : []
        case .exit(let reason):
            leaving = true
            return [.exit(reason: reason)]
        default:
            return []
        }
    }

    private mutating func answer(_ reply: TmuxReply, for what: Pending) -> [Effect] {
        switch what {
        case .ignored:
            guard !reply.succeeded else { return [] }
            return [.error(reply.text.joined(separator: " "))]
        case .windows:
            guard reply.succeeded else { return [.error(reply.text.joined(separator: " "))] }
            return list(reply.text.compactMap(TmuxWindow.init(line:)))
        case .info(let pane):
            guard case .waiting = panes[pane] else { return [] }
            let info = reply.text.first.flatMap(TmuxPaneInfo.init(line:))
            panes[pane] = .waiting(info, history: [])
            let history = info?.hasHistory == true ? send(TmuxCommand.history(pane), for: .history(pane: pane)) : []
            return history + send(TmuxCommand.screen(pane), for: .screen(pane: pane))
        case .history(let pane):
            guard case .waiting(let info, _) = panes[pane] else { return [] }
            panes[pane] = .waiting(info, history: reply.succeeded ? reply.lines : [])
            return []
        case .screen(let pane):
            guard case .waiting(let info, let history) = panes[pane] else { return [] }
            panes[pane] = .live
            let rows = reply.succeeded ? reply.lines : []
            return [.screen(pane: pane, (info ?? TmuxPaneInfo(pane: pane)).screen(history: history, rows: rows))]
        }
    }

    private func output(_ data: Data, pane: Int) -> [Effect] {
        panes[pane] == .live ? [.output(pane: pane, data)] : []
    }

    /// The reply of `list-windows`: new windows open, missing ones close,
    /// the others take the new layout and name.
    private mutating func list(_ listed: [TmuxWindow]) -> [Effect] {
        var effects: [Effect] = []
        let ids = Set(listed.map(\.id))
        for id in windows.keys.sorted() where !ids.contains(id) { effects += remove(id) }
        for window in listed.sorted(by: { $0.index < $1.index }) {
            if let known = windows[window.id] {
                if known.name != window.name { effects += receive(.windowRenamed(window.id, name: window.name)) }
                if known.layout != window.layout { effects += relayout(window.id, window.layout) }
                windows[window.id]?.index = window.index
                continue
            }
            let before = ordered.last { $0.index < window.index }?.id
            windows[window.id] = window
            effects.append(.open(window, after: before))
            for place in window.layout.panes { effects += sync(place.pane) }
        }
        if let active = listed.first(where: \.active) { effects.append(.activeWindow(active.id)) }
        return effects
    }

    private mutating func relayout(_ id: Int, _ layout: TmuxLayout) -> [Effect] {
        let old = Set(windows[id]?.layout.panes.map(\.pane) ?? [])
        windows[id]?.layout = layout
        let new = layout.panes.map(\.pane)
        for gone in old.subtracting(new) { panes[gone] = nil }
        return [.layout(window: id, layout)] + new.filter { !old.contains($0) }.flatMap { sync($0) }
    }

    private mutating func remove(_ id: Int) -> [Effect] {
        guard let window = windows.removeValue(forKey: id) else { return [] }
        for place in window.layout.panes { panes[place.pane] = nil }
        return [.close(window: id)]
    }

    /// Asks for a pane's cursor and modes; their reply asks for its capture.
    private mutating func sync(_ pane: Int) -> [Effect] {
        panes[pane] = .waiting(nil, history: [])
        return send(TmuxCommand.paneInfo(pane), for: .info(pane: pane))
    }

    private mutating func send(_ line: String, for what: Pending = .ignored) -> [Effect] {
        guard attached, !leaving else { return [] }
        pending.append(what)
        return [.send(line)]
    }
}
