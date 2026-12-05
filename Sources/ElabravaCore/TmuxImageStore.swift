import Foundation

/// The images of the tmux sessions (`KittyImageLog`), by session, kept in
/// the state folder (`images/<session>.kitty`) so that they outlive a
/// restart of the app: a tab that attaches to a session gets its images
/// before tmux draws the placeholder cells again. Without a folder (a test
/// copy) they are kept only while the app runs.
public final class TmuxImageStore {
    public let folder: URL?
    private let limit: Int
    private var logs: [String: KittyImageLog] = [:]
    /// The count of changes each log had when it was last saved or read.
    private var saved: [String: Int] = [:]

    public init(folder: URL?, limit: Int = 32 << 20) {
        self.folder = folder
        self.limit = limit
    }

    /// Reads output of a tab whose client shows `session`. True when this
    /// output changed its images, so a save is due.
    @discardableResult public func record(_ output: Data, session: String) -> Bool {
        // In place: a copy of the log for each output would copy its list.
        if logs[session] == nil { logs[session] = load(session) }
        let before = logs[session]?.changes
        logs[session]?.feed(output)
        return logs[session]?.changes != before
    }

    /// The commands that put the session's images back in a new terminal;
    /// empty when it has none.
    public func replay(session: String) -> Data {
        load(session).replay
    }

    /// Writes the logs that changed since they were saved or read; a log
    /// with no image takes its file away.
    public func save() {
        guard let folder else { return }
        for (session, log) in logs where log.changes != saved[session] {
            let file = Self.file(session, in: folder)
            if log.isEmpty {
                try? FileManager.default.removeItem(at: file)
            } else {
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try? log.replay.write(to: file, options: .atomic)
            }
            saved[session] = log.changes
        }
    }

    /// Forgets the sessions that do not run any more, and their files.
    public func keep(only sessions: Set<String>) {
        logs = logs.filter { sessions.contains($0.key) }
        guard let folder,
            let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        else { return }
        let kept = Set(sessions.map { Self.file($0, in: folder).lastPathComponent })
        for file in files where file.pathExtension == "kitty" && !kept.contains(file.lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    private func load(_ session: String) -> KittyImageLog {
        if let log = logs[session] { return log }
        var log = KittyImageLog(limit: limit)
        if let folder, let data = try? Data(contentsOf: Self.file(session, in: folder)) { log.feed(data) }
        logs[session] = log
        saved[session] = log.changes
        return log
    }

    /// A session's file: its name with every byte that is not a letter or
    /// a digit escaped, so any name is one file name.
    static func file(_ session: String, in folder: URL) -> URL {
        let name = session.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "session"
        return folder.appending(path: "\(name).kitty")
    }
}
