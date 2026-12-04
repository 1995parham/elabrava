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

        public init(name: String, path: String, session: String?) {
            self.name = name
            self.path = path
            self.session = session
        }
    }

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
    public static func find(environment: [String: String], home: String) -> [Layout] {
        guard let folder = folder(environment: environment, home: home),
            let names = try? FileManager.default.contentsOfDirectory(atPath: folder)
        else { return [] }
        return names.sorted().compactMap { file -> Layout? in
            let kind = (file as NSString).pathExtension.lowercased()
            guard !file.hasPrefix("."), ["yaml", "yml", "json"].contains(kind) else { return nil }
            let path = (folder as NSString).appendingPathComponent(file)
            guard let data = FileManager.default.contents(atPath: path) else { return nil }
            let text = String(decoding: data, as: UTF8.self)
            return Layout(
                name: (file as NSString).deletingPathExtension, path: path,
                session: kind == "json" ? jsonSession(text) : yamlSession(text))
        }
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
    /// name tmuxp keeps is loaded and attached by tmuxp itself.
    public static func command(tmux: String, tmuxp: String, layout: Layout) -> String {
        let load = "\(TmuxTabs.quoted(tmuxp)) load -y"
        guard let session = layout.session else { return "exec \(load) \(TmuxTabs.quoted(layout.path))" }
        return "\(TmuxTabs.quoted(tmux)) has-session -t \(TmuxTabs.quoted("=" + session)) 2>/dev/null || "
            + "\(load) -d \(TmuxTabs.quoted(layout.path)); " + TmuxTabs.command(tmux: tmux, session: session)
    }

    public static func directoryExists(_ path: String) -> Bool {
        var folder: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &folder) && folder.boolValue
    }
}
