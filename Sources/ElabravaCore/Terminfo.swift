import Foundation

/// Elabrava's terminfo entry, `xterm-elabrava`: xterm-256color with what
/// the terminal does beyond it (curly and coloured underlines, OSC 8,
/// synchronized output, the cursor's shape and colour, OSC 52, focus
/// reports, extended keys), from `Support/xterm-elabrava.terminfo`.
/// `just app` compiles it into `Contents/Resources/terminfo`, and a tab's
/// program gets `TERM=xterm-elabrava` with `TERMINFO` there. Without the
/// compiled entry (`swift test`, a build without it) the name stays
/// xterm-256color, which every system has.
public enum Terminfo {
    /// The entry's name, which `TERM` and XTGETTCAP `TN` give.
    public static let name = "xterm-elabrava"
    /// The name without the entry.
    public static let fallback = "xterm-256color"

    /// The app's compiled entry: `terminfo` in the bundle's resources.
    public static let bundled = folder(in: Bundle.main.resourceURL)

    /// `terminfo` in `resources` when it holds the compiled entry, under
    /// the first letter's hex code (`78/`, as macOS's tic writes it) or
    /// the letter itself (`x/`, other systems' tic); else nil.
    public static func folder(in resources: URL?) -> URL? {
        guard let folder = resources?.appending(path: "terminfo") else { return nil }
        let found = ["78", "x"].contains {
            FileManager.default.isReadableFile(atPath: folder.appending(path: "\($0)/\(name)").path)
        }
        return found ? folder : nil
    }

    /// The name `TERM` takes with the entry in `folder`.
    public static func term(folder: URL?) -> String { folder == nil ? fallback : name }

    /// `environment` with `TERM` and, with the entry, `TERMINFO` set to
    /// its folder. ncurses looks in `TERMINFO` first, then the person's
    /// `~/.terminfo`, `TERMINFO_DIRS` and the system's folder, so every
    /// other entry is still found; a `TERMINFO` of the person's own goes to
    /// the front of `TERMINFO_DIRS` (an empty item there is the system's
    /// folder), so it is searched too.
    public static func environment(_ environment: [String: String], folder: URL?) -> [String: String] {
        var changed = environment
        changed["TERM"] = term(folder: folder)
        guard let folder else { return changed }
        if let own = environment["TERMINFO"], !own.isEmpty, own != folder.path {
            changed["TERMINFO_DIRS"] = own + ":" + (environment["TERMINFO_DIRS"] ?? "")
        }
        changed["TERMINFO"] = folder.path
        return changed
    }
}
