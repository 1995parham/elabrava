import AppKit
import ElabravaCore

/// The preview below ⌘T's list (`docs/specs/tmux-tabs.md`, What each app
/// does, 3): the selected line's session, layout or host, read off the main
/// thread, one read at a time, the latest selection winning
/// (`AgentPreview.Turn`), as the agents view previews a pane. The palette
/// holds it through its `onSelect`; it holds the palette weakly, so an
/// answer that comes after the palette closed changes nothing, and a new
/// list has a new one.
@MainActor
final class TmuxPickerPreview {
    /// The read for a line, to run off the main thread; nil for a line with
    /// nothing to show. A test gives a recorder.
    typealias Work = (TmuxPicker.Target) -> (@Sendable () -> [String]?)?

    private weak var palette: CommandPalette?
    private let work: Work
    private var turn = AgentPreview.Turn<TmuxPicker.Target>()
    /// The read of the selected line, made once when it was selected.
    private var wantedRead: (@Sendable () -> [String]?)?

    /// Previews the selected line of `palette` now and at each change of
    /// the selection.
    init(palette: CommandPalette, work: @escaping Work) {
        self.palette = palette
        self.work = work
        palette.onSelect = { [self] item in select(item) }
        select(palette.rows.indices.contains(palette.selected) ? palette.rows[palette.selected].item : nil)
    }

    /// The selected line changed to `item` (nil for none). A line with
    /// nothing to read hides the preview; another line's lines stay until
    /// the new answer comes, so the view does not jump.
    private func select(_ item: PaletteItem?) {
        let target = item.flatMap { TmuxPicker.target($0.id) }
        wantedRead = target.flatMap(work)
        if wantedRead == nil { palette?.showPreview([]) }
        if turn.select(wantedRead == nil ? nil : target) != nil { start() }
    }

    /// Runs the selected line's read: the turn starts a read only for the
    /// line selected now.
    private func start() {
        guard let read = wantedRead else { return finished(nil) }
        TmuxTabs.ask(read) { [weak self] lines in self?.finished(lines) }
    }

    /// A read answered (nil: it failed): shown when it is the selected
    /// line's; the selected line's read starts when the selection moved.
    private func finished(_ lines: [String]?) {
        let (show, next) = turn.finished()
        if show { palette?.showPreview(lines ?? []) }
        if next != nil { start() }
    }

    /// The reads of the lines of a list: a running session's pane on the
    /// default server (`server` for a test), a layout's file and a host's
    /// entry in ssh's config under `home`. The shell, and a session that
    /// does not run ("New Session"), have none.
    static func work(
        tmux: String, environment: [String: String], server: String? = nil, home: String, sessions: Set<String>
    ) -> Work {
        { target in
            switch target {
            case .session(let name):
                guard sessions.contains(name) else { return nil }
                return { TmuxPicker.sessionPreview(name, tmux: tmux, environment: environment, server: server) }
            case .layout(let path):
                return { TmuxPicker.layoutPreview(path: path) }
            case .host(let host):
                return { TmuxPicker.hostPreview(host, home: home) }
            case .shell:
                return nil
            }
        }
    }
}
