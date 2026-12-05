import Foundation

/// The folder a shell reports (OSC 7) with the host it is on. A shell on a
/// server over ssh, or behind tmux on a server, reports a folder of that
/// server: it is shown with its host, and it is never a folder of this Mac,
/// so a new tab, the session and ⇧⌘T use only `local`.
public struct ShellFolder: Sendable, Equatable {
    /// The host the shell is on; nil for this Mac.
    public var host: String?
    /// The folder's path on its host.
    public var path: String

    public init(host: String? = nil, path: String) {
        self.host = host
        self.path = path
    }

    /// The folder on this Mac; nil on another host.
    public var local: String? { host == nil ? path : nil }

    /// As the control socket and the palette show it: the path on this Mac,
    /// else `host:path`, as scp writes it, which no local folder is.
    public var shown: String {
        host.map { "\($0):\(path)" } ?? path
    }
}

extension ShellIntegration {
    /// The folder and its host in a report of the working directory, as
    /// libghostty-vt keeps it: OSC 7's `file://host/path` (or Kitty's
    /// `kitty-shell-cwd://host/path`) with the host and, for `file://`, the
    /// path percent-decoded, or a bare path (OSC 9;9, OSC 1337 CurrentDir),
    /// which is on this Mac. The host is nil when it is this Mac
    /// (`isLocal`), else it loses control and format characters, since a
    /// program on any server writes it. Nil for an empty report and
    /// anything that is not a path.
    public static func shellFolder(fromReport report: String, hostName: String? = localHostName) -> ShellFolder? {
        if report.hasPrefix("/") { return ShellFolder(path: report) }
        for scheme in ["file://", "kitty-shell-cwd://"] where report.hasPrefix(scheme) {
            // The host runs to the first slash; the path is the rest.
            let rest = report.dropFirst(scheme.count)
            guard let slash = rest.firstIndex(of: "/") else { return nil }
            let encoded = String(rest[..<slash])
            let host = encoded.removingPercentEncoding ?? encoded
            guard let path = scheme == "file://" ? rest[slash...].removingPercentEncoding : String(rest[slash...])
            else { return nil }
            if isLocal(host, hostName: hostName) { return ShellFolder(path: path) }
            let shown = ProgramText.cleaned(host)
            return ShellFolder(host: shown.isEmpty ? "?" : shown, path: path)
        }
        return nil
    }
}
