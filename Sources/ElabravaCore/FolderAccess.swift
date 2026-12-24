import Foundation

/// The folders macOS guards with a question (TCC): a program in the terminal
/// reads them with Elabrava's permission, and when macOS has a "no" on
/// record, `ls ~/Documents` says "Operation not permitted" and never asks
/// again. The app finds that in the output and asks again.
public enum FolderAccess {
    public struct Folder: Sendable, Equatable {
        /// The name System Settings shows: "Documents".
        public var name: String
        public var path: String
        /// The TCC service, for `tccutil reset`.
        public var service: String
    }

    public static func folders(home: String) -> [Folder] {
        [
            Folder(name: "Desktop", path: home + "/Desktop", service: "SystemPolicyDesktopFolder"),
            Folder(name: "Documents", path: home + "/Documents", service: "SystemPolicyDocumentsFolder"),
            Folder(name: "Downloads", path: home + "/Downloads", service: "SystemPolicyDownloadsFolder"),
        ]
    }

    /// What `strerror(EPERM)` says; TCC refuses with EPERM, a file mode with
    /// EACCES ("Permission denied"), which asking again cannot fix.
    public static let denial = "Operation not permitted"

    /// What to do with a folder after the app's read and the tmux server's.
    public enum Step: Sendable, Equatable {
        /// Both read it: nothing to do.
        case readable
        /// Forget the answer and read again, which brings the dialog back.
        case askAgain
        /// Say that it is refused, with the way to System Settings.
        case tell
    }

    /// The step for a folder. A refused folder is asked again every time,
    /// also when it was asked before in this launch and the person allowed
    /// it (macOS can take a grant away while the app runs, as for a tmux
    /// server's programs); only a "no" the person gave in this launch
    /// (`declined`) goes straight to `tell`, so the dialog never loops.
    public static func step(appReads: Bool, serverReads: Bool, declined: Bool) -> Step {
        if appReads && serverReads { return .readable }
        return declined ? .tell : .askAgain
    }

    /// `tccutil` with the arguments that forget the answer for this app only.
    public static func reset(_ folder: Folder, bundle: String) -> [String] {
        ["reset", folder.service, bundle]
    }

    /// The tmux arguments that read `folder` in the tmux server's own
    /// process (`run-shell`), so the read has the responsible app of the
    /// server, as every pane's program has. A server started by an earlier
    /// Elabrava keeps that one, and macOS can refuse its programs while the
    /// app itself reads the folder. It prints `refused` only for a folder
    /// that is there and cannot be listed. `run-shell` expands formats, so
    /// each `#` is doubled.
    public static func probe(_ folder: Folder) -> [String] {
        let path = "'" + folder.path.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
        let command = "if ls \(path) >/dev/null 2>&1 || [ ! -e \(path) ]; then echo readable; else echo refused; fi"
        return ["run-shell", command.replacingOccurrences(of: "#", with: "##")]
    }

    /// Whether tmux's answer to `probe` says the folder is refused; no
    /// server or no answer is not a refusal.
    public static func refused(byTmux lines: [String]?) -> Bool {
        lines?.last == "refused"
    }

    /// Runs `probe` on tmux's default server (or `server`, a `-L` name).
    /// After a `tccutil reset` the read waits until the person answers the
    /// dialog, so `timeout` is long then.
    public static func refusedInTmux(
        _ folder: Folder, tmux: String, environment: [String: String], server: String? = nil,
        timeout: TimeInterval = 5
    ) -> Bool {
        refused(byTmux: TmuxTabs.lines(tmux: tmux, probe(folder), environment: environment, server: server, timeout: timeout))
    }
}

/// Finds `FolderAccess.denial` in a program's output, also when it comes
/// split over two reads, and says so at most once per `interval` seconds,
/// so a `find` that prints it a thousand times asks once.
public struct DenialWatch: Sendable {
    public var interval: Double
    private var tail = Data()
    private var last: Double?

    public init(interval: Double = 10) {
        self.interval = interval
    }

    /// True when `output` ends a denial and the last one was more than
    /// `interval` seconds before `time`.
    public mutating func feed(_ output: Data, at time: Double) -> Bool {
        // The bytes are searched as they are: decoding every output to a
        // String took most of the time of a long one.
        let bytes = tail + output
        // Enough of the end to hold the start of a denial cut in half.
        tail = Data(bytes.suffix(Self.denial.count - 1))
        guard Self.holdsDenial(bytes) else { return false }
        // The same denial must not count again with the next read.
        tail = Data()
        if let last, time - last < interval { return false }
        last = time
        return true
    }

    private static let denial = Array(FolderAccess.denial.utf8)

    private static func holdsDenial(_ bytes: Data) -> Bool {
        bytes.withUnsafeBytes { memmem($0.baseAddress, $0.count, denial, denial.count) != nil }
    }
}
