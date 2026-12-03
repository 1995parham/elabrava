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

    /// `tccutil` with the arguments that forget the answer for this app only.
    public static func reset(_ folder: Folder, bundle: String) -> [String] {
        ["reset", folder.service, bundle]
    }
}

/// Finds `FolderAccess.denial` in a program's output, also when it comes
/// split over two reads, and says so at most once per `interval` seconds,
/// so a `find` that prints it a thousand times asks once.
public struct DenialWatch: Sendable {
    public var interval: Double
    private var tail = ""
    private var last: Double?

    public init(interval: Double = 10) {
        self.interval = interval
    }

    /// True when `output` ends a denial and the last one was more than
    /// `interval` seconds before `time`.
    public mutating func feed(_ output: Data, at time: Double) -> Bool {
        let text = tail + String(decoding: output, as: UTF8.self)
        // Enough of the end to hold the start of a denial cut in half.
        tail = String(text.suffix(FolderAccess.denial.count - 1))
        guard text.contains(FolderAccess.denial) else { return false }
        // The same denial must not count again with the next read.
        tail = ""
        if let last, time - last < interval { return false }
        last = time
        return true
    }
}
