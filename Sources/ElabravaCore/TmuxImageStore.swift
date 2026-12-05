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
    /// Writes the files in the order they were asked for, off the main
    /// thread: a save can write up to `limit` bytes for each session.
    private let disk = DispatchQueue(label: "me.parham1995.elabrava.tmux-images", qos: .utility)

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
    /// with no image takes its file away. The bytes are taken here and
    /// written off the main thread; `waiting` waits for every write asked
    /// for so far, as the app does when it quits.
    public func save(waiting: Bool = false) {
        guard let folder else { return }
        var writes: [(file: URL, data: Data?)] = []
        for (session, log) in logs where log.changes != saved[session] {
            writes.append((Self.file(session, in: folder), log.isEmpty ? nil : log.replay))
            saved[session] = log.changes
        }
        if !writes.isEmpty { disk.async { [writes] in Self.write(writes, in: folder) } }
        if waiting { disk.sync {} }
    }

    /// The images can show what a program drew, so only the user may read
    /// them, as the session: the folder is 0700 and each file 0600.
    private static func write(_ writes: [(file: URL, data: Data?)], in folder: URL) {
        let manager = FileManager.default
        for (file, data) in writes {
            guard let data else {
                try? manager.removeItem(at: file)
                continue
            }
            try? manager.createDirectory(
                at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            // An older version made the folder with the default mode.
            try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            try? data.write(to: file, options: .atomic)
            try? manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        }
    }

    /// Forgets the sessions that do not run any more, and their files,
    /// after the writes asked for before.
    public func keep(only sessions: Set<String>) {
        logs = logs.filter { sessions.contains($0.key) }
        guard let folder else { return }
        let kept = Set(sessions.map { Self.file($0, in: folder).lastPathComponent })
        disk.async {
            let manager = FileManager.default
            guard let files = try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return }
            for file in files where file.pathExtension == "kitty" && !kept.contains(file.lastPathComponent) {
                try? manager.removeItem(at: file)
            }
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
