import Foundation
import Testing

@testable import ElabravaCore

/// The images of the tmux sessions across a restart.
@Suite struct TmuxImageStoreTests {
    private static let image = Data("\u{1B}_Ga=T,U=1,i=1;QUJD\u{1B}\\".utf8)

    private static func folder() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "elabrava-images-\(UUID().uuidString)")
    }

    @Test func aSessionsImagesComeBackInTheNextApp() throws {
        let folder = Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = TmuxImageStore(folder: folder)
        #expect(store.record(Data("hola ".utf8) + Self.image, session: "کار 🌙"))
        #expect(!store.record(Data("more text".utf8), session: "کار 🌙"))
        store.save(waiting: true)
        #expect(!store.record(Data("more".utf8), session: "کار 🌙"))
        let next = TmuxImageStore(folder: folder)
        #expect(next.replay(session: "کار 🌙") == Self.image)
        #expect(next.replay(session: "Main").isEmpty)
    }

    @Test func aDeletedImageTakesTheFileAway() throws {
        let folder = Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = TmuxImageStore(folder: folder)
        store.record(Self.image, session: "Main")
        store.save(waiting: true)
        let file = TmuxImageStore.file("Main", in: folder)
        #expect(FileManager.default.fileExists(atPath: file.path))
        store.record(Data("\u{1B}_Ga=d\u{1B}\\".utf8), session: "Main")
        store.save(waiting: true)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func onlyTheSessionsThatRunAreKept() throws {
        let folder = Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = TmuxImageStore(folder: folder)
        store.record(Self.image, session: "Main")
        store.record(Self.image, session: "a/b")
        store.save(waiting: true)
        store.keep(only: ["Main"])
        store.save(waiting: true)
        #expect(store.replay(session: "a/b").isEmpty)
        #expect(TmuxImageStore(folder: folder).replay(session: "Main") == Self.image)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["Main.kitty"])
    }

    @Test func withNoFolderTheyAreKeptWhileTheAppRuns() {
        let store = TmuxImageStore(folder: nil)
        store.record(Self.image, session: "Main")
        store.save(waiting: true)
        #expect(store.replay(session: "Main") == Self.image)
    }

    /// The writes go off the main thread in the order they were asked for:
    /// a save, then a save of the image deleted, takes the file away.
    @Test func theWritesKeepTheirOrder() throws {
        let folder = Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = TmuxImageStore(folder: folder)
        let file = TmuxImageStore.file("Main", in: folder)
        for _ in 0..<20 {
            store.record(Self.image, session: "Main")
            store.save()
            store.record(Data("\u{1B}_Ga=d\u{1B}\\".utf8), session: "Main")
            store.save()
        }
        store.save(waiting: true)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        store.record(Self.image, session: "Main")
        store.save()
        store.keep(only: [])
        store.save(waiting: true)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    /// Only the user may read the images: the folder is 0700 and a file
    /// 0600, also in a folder an older version made with the default mode.
    @Test func theFolderAndTheFilesAreTheUsersOnly() throws {
        let folder = Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        func mode(_ url: URL) throws -> Int {
            try #require(FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int)
        }
        let store = TmuxImageStore(folder: folder)
        store.record(Self.image, session: "Main")
        store.save(waiting: true)
        #expect(try mode(folder) == 0o700)
        #expect(try mode(TmuxImageStore.file("Main", in: folder)) == 0o600)

        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        store.record(Self.image, session: "Other")
        store.save(waiting: true)
        #expect(try mode(folder) == 0o700)
        #expect(try mode(TmuxImageStore.file("Other", in: folder)) == 0o600)
    }
}
