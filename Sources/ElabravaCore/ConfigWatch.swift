import Foundation

/// Watches the config file and calls `onChange` on the main queue when its
/// contents change, a short `delay` after the last event, so an editor's
/// save of several steps is one change.
///
/// The file is often a link into a dotfiles repository, and editors save by
/// writing a new file and renaming it over the old one, which leaves a
/// watch on the old file with nothing to see. So it watches the file's
/// folder, the folder of the file the link points to, and the file itself
/// (for a write in place), and opens them all again after each change. A
/// folder that is not there yet is watched through the nearest one that is.
/// Only a change of the contents counts: a save of the same text, or
/// another file of the folder, calls nothing. `follow` adds the theme files
/// the config names, watched the same way.
@MainActor
public final class ConfigWatch {
    private let url: URL
    /// The config file, then the files `follow` gave.
    private var files: [URL]
    private let delay: DispatchTimeInterval
    private let onChange: @MainActor () -> Void
    private var sources: [DispatchSourceFileSystemObject] = []
    private var pending: DispatchWorkItem?
    private var contents: [Data?]

    public init(url: URL, delay: DispatchTimeInterval = .milliseconds(200), onChange: @escaping @MainActor () -> Void) {
        self.url = url
        self.delay = delay
        self.onChange = onChange
        files = [url]
        contents = files.map { FileManager.default.contents(atPath: $0.path) }
        watch()
    }

    /// Watches these files too, in place of the ones of the last call; their
    /// contents now are the ones a change is measured from.
    public func follow(_ others: [URL]) {
        var all = [url]
        for file in others where !all.contains(file) { all.append(file) }
        guard all != files else { return }
        files = all
        contents = files.map { FileManager.default.contents(atPath: $0.path) }
        watch()
    }

    isolated deinit { stop() }

    public func stop() {
        pending?.cancel()
        for source in sources { source.cancel() }
        sources = []
    }

    /// The paths to watch: the folders first, then the files.
    var paths: [String] {
        var folders = files.flatMap {
            [$0.deletingLastPathComponent(), $0.resolvingSymlinksInPath().deletingLastPathComponent()]
        }
        .map(Self.existing)
        folders = folders.enumerated().filter { index, path in !folders[..<index].contains(path) }.map(\.element)
        return folders + files.map(\.path)
    }

    private func watch() {
        stop()
        for path in paths {
            let fd = open(path, O_EVTONLY)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd, eventMask: [.write, .extend, .delete, .rename, .attrib], queue: .main)
            source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.changed() } }
            source.setCancelHandler { close(fd) }
            source.resume()
            sources.append(source)
        }
    }

    private func changed() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.settle() } }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// After the events stopped: the file may be a new one, or a new link.
    private func settle() {
        watch()
        let now = files.map { FileManager.default.contents(atPath: $0.path) }
        guard now != contents else { return }
        contents = now
        onChange()
    }

    /// The folder, else the nearest folder above it that is there.
    private static func existing(_ folder: URL) -> String {
        var folder = folder.standardizedFileURL
        var isFolder: ObjCBool = false
        while !(FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder) && isFolder.boolValue),
            folder.path != "/"
        {
            folder = folder.deletingLastPathComponent()
        }
        return folder.path
    }
}
