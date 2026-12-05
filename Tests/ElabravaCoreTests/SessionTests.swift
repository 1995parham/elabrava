import CoreGraphics
import Foundation
import Testing

@testable import ElabravaCore

@Suite struct SessionTests {
    private let session = Session(windows: [
        Session.Window(
            frame: Session.Frame(CGRect(x: 100, y: 200, width: 900, height: 560)),
            tabs: [
                Session.Tab(folder: "/tmp/a b", title: "vim"),
                Session.Tab(folder: nil, title: "Elabrava"),
                Session.Tab(folder: "/tmp/پوشه", title: "عنوان"),
            ],
            selected: 2),
        Session.Window(
            frame: Session.Frame(CGRect(x: -1200, y: 40, width: 600, height: 400)),
            tabs: [Session.Tab(folder: "/", title: "root")], selected: 0),
    ])

    @Test func aSessionComesBackFromItsFile() throws {
        let data = try session.encoded()
        #expect(Session.decoded(from: data) == session)
        // The same session is the same bytes.
        #expect(try session.encoded() == data)
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("\"version\" : 1"))
        #expect(text.contains("\"/tmp/a b\""))
    }

    @Test func aFileThatIsNotASessionIsNone() {
        #expect(Session.decoded(from: Data("not json".utf8)) == nil)
        #expect(Session.decoded(from: Data("{}".utf8)) == nil)
        #expect(Session.decoded(from: Data(#"{"version": 2, "windows": []}"#.utf8)) == nil)
        #expect(Session.decoded(from: Data(#"{"version": 1, "windows": []}"#.utf8)) == Session(windows: []))
    }

    @Test func anEmptyWindowIsDroppedAndABadSelectionTakesTheFirstTab() {
        let text = """
            {"version": 1, "windows": [
              {"frame": {"x": 0, "y": 0, "width": 10, "height": 10}, "tabs": [], "selected": 0},
              {"frame": {"x": 0, "y": 0, "width": 10, "height": 10},
               "tabs": [{"title": "a"}, {"folder": "/b", "title": "b"}], "selected": 7}
            ]}
            """
        let decoded = Session.decoded(from: Data(text.utf8))
        #expect(decoded?.windows.count == 1)
        #expect(decoded?.windows.first?.selected == 0)
        #expect(decoded?.windows.first?.tabs == [Session.Tab(folder: nil, title: "a"), Session.Tab(folder: "/b", title: "b")])
    }

    @Test func itIsSavedAndLoadedInItsFolder() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "elabrava-session-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "state/session.json")
        #expect(Session.load(from: url) == nil)
        try session.save(to: url)
        #expect(Session.load(from: url) == session)
        // Titles can hold a command line's words: only the user reads them.
        let manager = FileManager.default
        let made = try manager.attributesOfItem(atPath: url.deletingLastPathComponent().path)
        #expect((made[.posixPermissions] as? NSNumber)?.intValue == 0o700)
        let file = try manager.attributesOfItem(atPath: url.path)
        #expect((file[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        try session.save(to: url)
        let again = try manager.attributesOfItem(atPath: url.path)
        #expect((again[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        // A file another program left open to all is replaced by a new one
        // of the user, and no temporary file stays.
        try manager.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        try session.save(to: url)
        let replaced = try manager.attributesOfItem(atPath: url.path)
        #expect((replaced[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        #expect(Session.load(from: url) == session)
        #expect(try manager.contentsOfDirectory(atPath: url.deletingLastPathComponent().path) == ["session.json"])
    }

    @Test func onlyTheCommandLineMakesATestCopy() {
        let app = "/Applications/Elabrava.app/Contents/MacOS/Elabrava"
        #expect(Session.ignoresPersistence(arguments: [app, "-ApplePersistenceIgnoreState", "YES"]))
        #expect(Session.ignoresPersistence(arguments: [app, "-ApplePersistenceIgnoreState", "true"]))
        #expect(!Session.ignoresPersistence(arguments: [app, "-ApplePersistenceIgnoreState", "NO"]))
        #expect(!Session.ignoresPersistence(arguments: [app]))
        #expect(!Session.ignoresPersistence(arguments: [app, "-ApplePersistenceIgnoreState"]))
        let key = "-ApplePersistenceIgnoreState"
        #expect(!Session.ignoresPersistence(arguments: [app, key, "YES", key, "NO"]))
    }

    @Test func theStateFolderFollowsTheEnvironment() {
        let home = "/Users/someone"
        #expect(Session.url(environment: [:], home: home)?.path == "/Users/someone/.local/state/elabrava/session.json")
        #expect(Session.url(environment: ["XDG_STATE_HOME": "/x/state"], home: home)?.path == "/x/state/elabrava/session.json")
        #expect(Session.url(environment: ["XDG_STATE_HOME": ""], home: home)?.path.hasPrefix("/Users/someone/.local") == true)
        #expect(
            Session.url(environment: ["ELABRAVA_STATE": "/tmp/t", "XDG_STATE_HOME": "/x"], home: home)?.path
                == "/tmp/t/session.json")
        // A test copy started to ignore the saved state touches none, unless
        // it names a state folder of its own.
        #expect(Session.url(environment: [:], ignoresPersistence: true, home: home) == nil)
        #expect(Session.url(environment: ["XDG_STATE_HOME": "/x"], ignoresPersistence: true, home: home) == nil)
        #expect(
            Session.url(environment: ["ELABRAVA_STATE": "/tmp/t"], ignoresPersistence: true, home: home)?.path
                == "/tmp/t/session.json")
    }

    @Test func aFolderThatIsGoneIsTheHomeFolder() {
        let folders: Set = ["/tmp/a", "/"]
        let isFolder = { folders.contains($0) }
        #expect(Session.folder("/tmp/a", isFolder: isFolder) == "/tmp/a")
        #expect(Session.folder("/tmp/gone", isFolder: isFolder) == nil)
        #expect(Session.folder(nil, isFolder: isFolder) == nil)
        #expect(Session.folder("tmp/a", isFolder: { _ in true }) == nil)
    }

    @Test func aFolderIsAFolderAndAFileIsNot() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "elabrava-folder-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "notes.txt")
        try Data("synthetic".utf8).write(to: file)
        let link = folder.appending(path: "link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder)
        #expect(FileManager.default.isFolder(atPath: folder.path))
        #expect(FileManager.default.isFolder(atPath: link.path))
        #expect(!FileManager.default.isFolder(atPath: file.path))
        #expect(!FileManager.default.isFolder(atPath: folder.appending(path: "gone").path))
    }

    @Test func aFrameOffEveryScreenGoesToTheMainScreen() {
        let main = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let left = CGRect(x: -1920, y: 0, width: 1920, height: 1055)
        let frame = CGRect(x: -1200, y: 40, width: 600, height: 400)
        // On the second screen while it is there.
        #expect(Session.place(frame, on: [main, left]) == frame)
        // In the middle of the main screen when it is gone.
        #expect(Session.place(frame, on: [main]) == CGRect(x: 420, y: 237.5, width: 600, height: 400).integral)
        // Cut to the screen when it is bigger.
        let big = CGRect(x: 3000, y: 0, width: 2000, height: 1200)
        #expect(Session.place(big, on: [main])?.size == CGSize(width: 1440, height: 875))
        // Its title bar above the screen's top is off the screen too.
        let high = CGRect(x: 100, y: 900, width: 600, height: 400)
        #expect(Session.place(high, on: [main]) != high)
        #expect(Session.place(frame, on: []) == nil)
    }

    @Test func theClosedTabsKeepTheLastTen() {
        var closed = ClosedTabs<Int>()
        #expect(closed.isEmpty)
        #expect(closed.pop() == nil)
        for number in 1...12 { closed.push(.init(folder: "/\(number)", title: "\(number)", place: number)) }
        #expect(closed.entries.count == 10)
        #expect(closed.pop()?.place == 12)
        #expect(closed.pop()?.folder == "/11")
        #expect(closed.entries.first?.place == 3)
    }
}
