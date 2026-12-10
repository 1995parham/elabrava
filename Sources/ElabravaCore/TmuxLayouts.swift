import Foundation

/// tmuxp's layouts for `[tmux] tabs`: ⌘T lists them, and a tab for one
/// loads it with tmuxp when its session does not run, then attaches.
public enum TmuxLayouts {
    /// A layout file of tmuxp.
    public struct Layout: Sendable, Equatable {
        /// The file's name without its extension, as `tmuxp load` takes it.
        public var name: String
        /// The file's full path.
        public var path: String
        /// Its `session_name`; nil when the file has none that tmuxp keeps
        /// as it is (one with a `$`, which tmuxp expands).
        public var session: String?
        /// This Mac's layout (`[tmux] host_layout`): its file is named after
        /// the host, in tmuxp's folder or in its `hosts` folder.
        public var forHost: Bool

        public init(name: String, path: String, session: String?, forHost: Bool = false) {
            self.name = name
            self.path = path
            self.session = session
            self.forHost = forHost
        }
    }

    /// The folder in tmuxp's folder that holds a layout for each host. tmuxp
    /// does not list it, and neither does ⌘T, but for this Mac's file.
    static let hostsFolder = "hosts"
    static let kinds = ["yaml", "yml", "json"]

    /// The folder tmuxp reads its layouts from: the first that exists of
    /// `$TMUXP_CONFIGDIR`, `$XDG_CONFIG_HOME/tmuxp` (`~/.config/tmuxp`
    /// when it is not set) and `~/.tmuxp`. Nil when there is none.
    public static func folder(
        environment: [String: String], home: String, exists: (String) -> Bool = directoryExists
    ) -> String? {
        let xdg = environment["XDG_CONFIG_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? "\(home)/.config"
        let folders = [environment["TMUXP_CONFIGDIR"].flatMap { $0.isEmpty ? nil : $0 }, "\(xdg)/tmuxp", "\(home)/.tmuxp"]
        return folders.compactMap(\.self).map { ($0 as NSString).expandingTildeInPath }.first(where: exists)
    }

    /// The layouts in tmuxp's folder: its `.yaml`, `.yml` and `.json` files,
    /// by name. Empty when there is no folder.
    /// With `host` (this Mac's short name), the layout named after it is
    /// this Mac's (`forHost`): `hosts/<host>` first, then `<host>` in the
    /// folder, the name's case ignored. One in `hosts` is added to the list;
    /// a layout of the folder that is the same file (a link to it) is
    /// marked instead, so the file shows once.
    public static func find(environment: [String: String], home: String, host: String? = nil) -> [Layout] {
        guard let folder = folder(environment: environment, home: home) else { return [] }
        var layouts = files(in: folder).compactMap { layout(at: (folder as NSString).appendingPathComponent($0)) }
        guard let host = host.flatMap({ $0.isEmpty ? nil : $0.lowercased() }) else { return layouts }
        let hosts = (folder as NSString).appendingPathComponent(hostsFolder)
        let named = { (place: String) in
            files(in: place).first { ($0 as NSString).deletingPathExtension.lowercased() == host }
                .map { (place as NSString).appendingPathComponent($0) }
        }
        guard let path = named(hosts) ?? named(folder) else { return layouts }
        let real = (path as NSString).resolvingSymlinksInPath
        if let index = layouts.firstIndex(where: { ($0.path as NSString).resolvingSymlinksInPath == real }) {
            layouts[index].forHost = true
        } else if var layout = layout(at: path) {
            layout.forHost = true
            layouts.append(layout)
        }
        return layouts
    }

    /// The layout files of `folder`, not hidden, by name.
    private static func files(in folder: String) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        return names.sorted().filter { !$0.hasPrefix(".") && kinds.contains(($0 as NSString).pathExtension.lowercased()) }
    }

    /// The layout of the file at `path`; nil when it cannot be read.
    private static func layout(at path: String) -> Layout? {
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        let text = String(decoding: data, as: UTF8.self)
        let file = (path as NSString).lastPathComponent
        return Layout(
            name: (file as NSString).deletingPathExtension, path: path,
            session: (file as NSString).pathExtension.lowercased() == "json" ? jsonSession(text) : yamlSession(text))
    }

    /// This Mac's short host name, as `hostname -s` gives it: the name up
    /// to the first dot. Not `ProcessInfo.hostName`, which may ask DNS.
    public static func hostName() -> String {
        var buffer = [CChar](repeating: 0, count: 256)
        guard gethostname(&buffer, buffer.count) == 0 else { return "" }
        return shortName(String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self))
    }

    static func shortName(_ name: String) -> String {
        String(name.prefix { $0 != "." })
    }

    /// The `session_name` of a YAML layout: the first line at the top level
    /// that sets it, without its quotes or its comment.
    static func yamlSession(_ text: String) -> String? {
        for line in text.split(whereSeparator: \.isNewline) where line.hasPrefix("session_name") {
            let rest = line.dropFirst("session_name".count).drop { $0 == " " || $0 == "\t" }
            guard rest.first == ":" else { continue }
            var value = rest.dropFirst().trimmingCharacters(in: .whitespaces)
            if let quote = value.first, quote == "\"" || quote == "'" {
                // YAML writes a ' in single quotes as ''.
                let body = value.dropFirst().replacingOccurrences(of: "''", with: quote == "'" ? "\u{0}" : "''")
                guard let end = body.firstIndex(of: quote) else { return nil }
                value = body[..<end].replacingOccurrences(of: "\u{0}", with: "'")
            } else if let comment = value.range(of: " #") {
                value = value[..<comment.lowerBound].trimmingCharacters(in: .whitespaces)
            }
            return kept(value)
        }
        return nil
    }

    /// The `session_name` of a JSON layout.
    static func jsonSession(_ text: String) -> String? {
        let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
        return (object?["session_name"] as? String).flatMap(kept)
    }

    /// A name as tmuxp gives it to tmux: nil when it is empty or has a `$`,
    /// which tmuxp expands.
    private static func kept(_ name: String) -> String? {
        name.isEmpty || name.contains("$") ? nil : name
    }

    /// The command a tab's shell runs for `layout`: tmuxp loads it, without
    /// attaching (`-d`) or asking (`-y`), when its session does not run;
    /// then the tab attaches as a session's tab does. A layout with no
    /// name tmuxp keeps is loaded and attached by tmuxp itself. `starter`
    /// goes first, as in `TmuxTabs.command`.
    public static func command(tmux: String, tmuxp: String, layout: Layout, starter: String = "") -> String {
        let load = "\(TmuxTabs.quoted(tmuxp)) load -y"
        guard let session = layout.session else { return starter + "exec \(load) \(TmuxTabs.quoted(layout.path))" }
        return starter + "\(TmuxTabs.quoted(tmux)) has-session -t \(TmuxTabs.quoted("=" + session)) 2>/dev/null || "
            + "\(load) -d \(TmuxTabs.quoted(layout.path)); " + TmuxTabs.command(tmux: tmux, session: session)
    }

    public static func directoryExists(_ path: String) -> Bool {
        var folder: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &folder) && folder.boolValue
    }
}
