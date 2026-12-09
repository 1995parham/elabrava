import AppKit
import ElabravaCore
import os

/// Gets back a folder that macOS keeps a "no" for. A program in the terminal
/// reads Desktop, Documents and Downloads with Elabrava's permission, so
/// Elabrava reads each one itself, and also through tmux's default server
/// (`FolderAccess.probe`), whose programs keep the responsible app of the
/// Elabrava that started the server. A folder either cannot read has its
/// answer forgotten with `tccutil reset` (for this app only) and is read
/// again where it was refused, which brings the macOS dialog back. A
/// second "no" in one launch is said once, with the way to System Settings.
@MainActor
final class FolderGuard {
    private let log = Logger(subsystem: "me.parham1995.elabrava", category: "folders")
    private let folders: [FolderAccess.Folder]
    private let environment: [String: String]
    /// The services asked again in this launch: one dialog each, no loop.
    private var asked: Set<String> = []
    private var checking = false

    init(
        home: String = FileManager.default.homeDirectoryForCurrentUser.path,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) {
        folders = FolderAccess.folders(home: home)
        self.environment = environment
    }

    /// Checks every folder away from the main thread (the dialog blocks the
    /// read that brought it); `again` is the menu's, which asks also for a
    /// folder asked before in this launch.
    func check(from window: NSWindow?, again: Bool = false) {
        guard !checking, let bundle = Bundle.main.bundleIdentifier else { return }
        checking = true
        if again { asked = [] }
        let (folders, asked, log, environment) = (folders, asked, log, environment)
        let tmux = TmuxTabs.program(environment: environment)
        Task.detached {
            var reasked: [String] = []
            var refused: [FolderAccess.Folder] = []
            func inTmux(_ folder: FolderAccess.Folder, timeout: TimeInterval = 5) -> Bool {
                guard let tmux else { return true }
                return !FolderAccess.refusedInTmux(folder, tmux: tmux, environment: environment, timeout: timeout)
            }
            for folder in folders {
                let app = Self.readable(folder.path)
                let server = inTmux(folder)
                if app && server { continue }
                if !asked.contains(folder.service) {
                    log.info(
                        "asking again for \(folder.name, privacy: .public) (app: \(app), tmux: \(server))")
                    Self.tccutil(FolderAccess.reset(folder, bundle: bundle), log: log)
                    reasked.append(folder.service)
                    // The read that brings the dialog back waits for the answer.
                    if !server, !inTmux(folder, timeout: 600) {
                        refused.append(folder)
                        continue
                    }
                    if Self.readable(folder.path), inTmux(folder) { continue }
                }
                refused.append(folder)
            }
            await MainActor.run { [reasked, refused] in
                self.asked.formUnion(reasked)
                self.checking = false
                self.tell(refused, from: window)
            }
        }
    }

    /// A folder that is not there is not refused.
    private nonisolated static func readable(_ path: String) -> Bool {
        guard let directory = opendir(path) else { return errno != EPERM }
        closedir(directory)
        return true
    }

    private nonisolated static func tccutil(_ arguments: [String], log: Logger) {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/tccutil")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            if process.terminationStatus != 0 {
                log.error("tccutil \(arguments, privacy: .public) ended with \(process.terminationStatus)")
            }
        } catch {
            log.error("tccutil did not start: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func tell(_ refused: [FolderAccess.Folder], from window: NSWindow?) {
        guard !refused.isEmpty else { return }
        let names = refused.map(\.name).joined(separator: ", ")
        log.error("still no access to \(names, privacy: .public)")
        let alert = NSAlert()
        alert.messageText = "Programs in Elabrava cannot read \(names)"
        alert.informativeText =
            "macOS said no. Allow Elabrava in System Settings › Privacy & Security › Files & Folders, then run the command again."
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Not Now")
        let open = { (response: NSApplication.ModalResponse) in
            guard response == .alertFirstButtonReturn,
                let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")
            else { return }
            NSWorkspace.shared.open(url)
        }
        // The window may have gone while macOS asked (the quick terminal
        // hides when its dialog takes the keys): a sheet on it would not show.
        if let window, window.isVisible {
            alert.beginSheetModal(for: window, completionHandler: open)
        } else {
            NSApp.activate()
            open(alert.runModal())
        }
    }
}
