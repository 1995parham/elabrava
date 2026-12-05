import CoreGraphics
import Foundation

/// The windows and tabs the app had when it quit, which the next launch
/// opens again (`[session] restore`): each window's frame, its tabs from
/// left to right with each tab's folder and title, and the selected tab.
/// A tab comes back as a new shell in its folder; no process and no
/// scrollback is kept. The quick terminal is never part of it.
///
/// It is a JSON file of the app's own, `session.json` in the state folder
/// (`stateFolder(environment:)`), never in the config folder.
public struct Session: Codable, Sendable, Equatable {
    /// One tab: the folder its shell last reported (OSC 7), nil when it
    /// reported none, and its title.
    public struct Tab: Codable, Sendable, Equatable {
        public var folder: String?
        public var title: String

        public init(folder: String?, title: String) {
            self.folder = folder
            self.title = title
        }
    }

    /// A window's frame in AppKit's screen coordinates (the origin at the
    /// bottom left of the main screen).
    public struct Frame: Codable, Sendable, Equatable {
        public var x: Double
        public var y: Double
        public var width: Double
        public var height: Double

        public init(_ rect: CGRect) {
            x = rect.origin.x
            y = rect.origin.y
            width = rect.width
            height = rect.height
        }

        public var rect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
    }

    /// One window: its tabs from left to right and which one is selected.
    public struct Window: Codable, Sendable, Equatable {
        public var frame: Frame
        public var tabs: [Tab]
        /// The selected tab's place in `tabs`.
        public var selected: Int

        public init(frame: Frame, tabs: [Tab], selected: Int) {
            self.frame = frame
            self.tabs = tabs
            self.selected = selected
        }
    }

    /// The file's format; a file of another version is not read.
    public static let version = 1

    public var version = Session.version
    /// From the window at the back to the window in front, the order to
    /// open them in.
    public var windows: [Window]

    public init(windows: [Window]) { self.windows = windows }

    // MARK: The file

    /// The file as JSON, its keys sorted so that two saves of one session
    /// are the same bytes.
    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    /// A session from a file's bytes; nil for bytes that are not one or of
    /// another version. A window with no tabs is dropped, and a selected
    /// place out of range selects the first tab.
    public static func decoded(from data: Data) -> Session? {
        guard var session = try? JSONDecoder().decode(Session.self, from: data), session.version == version else {
            return nil
        }
        session.windows = session.windows.filter { !$0.tabs.isEmpty }.map { window in
            var window = window
            if !window.tabs.indices.contains(window.selected) { window.selected = 0 }
            return window
        }
        return session
    }

    /// The session in the file at `url`; nil when there is none or it
    /// cannot be read.
    public static func load(from url: URL) -> Session? {
        (try? Data(contentsOf: url)).flatMap(decoded(from:))
    }

    /// Writes the session to `url` in one step (a reader never sees half a
    /// file), and makes its folder first. Window titles can hold what a
    /// command line held, so only the user may read them: a folder this
    /// makes is 0700, as the control socket's, and the file is 0600 from
    /// its start: a new file in the same folder, made with `O_EXCL` and
    /// that mode, written, synced, then renamed over the old one.
    public func save(to url: URL) throws {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let data = try encoded()
        let temporary = folder.appending(path: ".\(url.lastPathComponent).\(UUID().uuidString)").path
        func failure(_ call: String) -> Error {
            let code = errno
            return NSError(
                domain: NSPOSIXErrorDomain, code: Int(code),
                userInfo: [NSLocalizedDescriptionKey: "\(call) \(temporary): \(String(cString: strerror(code)))"])
        }
        let fd = open(temporary, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw failure("open") }
        var written = 0
        do {
            defer { close(fd) }
            guard fchmod(fd, 0o600) == 0 else { throw failure("fchmod") }
            while written < data.count {
                let count = data.withUnsafeBytes { write(fd, $0.baseAddress! + written, $0.count - written) }
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { throw failure("write") }
                written += count
            }
            guard fsync(fd) == 0 else { throw failure("fsync") }
        } catch {
            unlink(temporary)
            throw error
        }
        guard rename(temporary, url.path) == 0 else {
            let error = failure("rename")
            unlink(temporary)
            throw error
        }
    }

    // MARK: The place

    /// The folder of the app's own state: `$ELABRAVA_STATE`, else
    /// `$XDG_STATE_HOME/elabrava`, else `~/.local/state/elabrava`, as the
    /// control socket's. Nil when the app was started with
    /// `-ApplePersistenceIgnoreState YES` (`ignoresPersistence`) and no
    /// `$ELABRAVA_STATE`: a test copy then neither reads nor writes the
    /// person's session.
    public static func stateFolder(
        environment: [String: String], ignoresPersistence: Bool = false, home: String = NSHomeDirectory()
    ) -> URL? {
        if let path = environment["ELABRAVA_STATE"], !path.isEmpty { return URL(filePath: path, directoryHint: .isDirectory) }
        if ignoresPersistence { return nil }
        let state = environment["XDG_STATE_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? home + "/.local/state"
        return URL(filePath: state, directoryHint: .isDirectory).appending(path: "elabrava", directoryHint: .isDirectory)
    }

    /// Whether the command line says `-ApplePersistenceIgnoreState YES`
    /// (or `true`, or `1`), the last such pair winning. Only the arguments
    /// count: the same key in the global defaults, which many people set
    /// so that macOS opens no windows again, is not a test copy.
    public static func ignoresPersistence(arguments: [String]) -> Bool {
        let values = zip(arguments, arguments.dropFirst()).filter { $0.0 == "-ApplePersistenceIgnoreState" }.map(\.1)
        guard let value = values.last else { return false }
        return ["yes", "true", "1"].contains(value.lowercased())
    }

    /// The session's file in the state folder.
    public static func url(
        environment: [String: String], ignoresPersistence: Bool = false, home: String = NSHomeDirectory()
    ) -> URL? {
        stateFolder(environment: environment, ignoresPersistence: ignoresPersistence, home: home)?
            .appending(path: "session.json")
    }

    // MARK: Opening it again

    /// The folder a restored tab starts in: `folder` when `isFolder` says it
    /// is still a folder, else nil, which is the home folder.
    public static func folder(_ folder: String?, isFolder: (String) -> Bool) -> String? {
        guard let folder, folder.hasPrefix("/"), isFolder(folder) else { return nil }
        return folder
    }

    /// Where a saved frame goes on the screens there are now (their visible
    /// frames, the main screen first): the same frame when a screen still
    /// shows enough of its title bar to drag it, else the same size (cut to
    /// the screen) in the middle of the main screen. Nil when there is no
    /// screen.
    public static func place(_ frame: CGRect, on screens: [CGRect]) -> CGRect? {
        guard let main = screens.first else { return nil }
        // The title bar: the frame's top 28 points.
        let titleBar = CGRect(x: frame.minX, y: frame.maxY - 28, width: frame.width, height: 28)
        if screens.contains(where: { $0.intersection(titleBar).width >= 40 && $0.intersection(titleBar).height >= 10 }) {
            return frame
        }
        let width = min(frame.width, main.width)
        let height = min(frame.height, main.height)
        return CGRect(x: main.midX - width / 2, y: main.midY - height / 2, width: width, height: height).integral
    }
}

/// The tabs closed last, newest on top, for ⇧⌘T: up to `limit`, the oldest
/// dropped first. `Place` is where a tab was (its window, for the app),
/// kept as the caller gives it.
public struct ClosedTabs<Place> {
    /// A closed tab: its folder, its title and where it was.
    public struct Entry {
        public var folder: String?
        public var title: String
        public var place: Place

        public init(folder: String?, title: String, place: Place) {
            self.folder = folder
            self.title = title
            self.place = place
        }
    }

    public static var limit: Int { 10 }

    public private(set) var entries: [Entry] = []

    public init() {}

    public var isEmpty: Bool { entries.isEmpty }

    /// Keeps a closed tab on top.
    public mutating func push(_ entry: Entry) {
        entries.append(entry)
        if entries.count > Self.limit { entries.removeFirst(entries.count - Self.limit) }
    }

    /// The tab closed last, taken off the stack.
    public mutating func pop() -> Entry? { entries.popLast() }
}

extension FileManager {
    /// Whether `path` is a folder now (a link to one counts).
    public func isFolder(atPath path: String) -> Bool {
        var isFolder: ObjCBool = false
        return fileExists(atPath: path, isDirectory: &isFolder) && isFolder.boolValue
    }
}
