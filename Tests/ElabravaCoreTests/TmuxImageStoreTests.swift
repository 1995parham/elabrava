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
        store.save()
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
        store.save()
        let file = TmuxImageStore.file("Main", in: folder)
        #expect(FileManager.default.fileExists(atPath: file.path))
        store.record(Data("\u{1B}_Ga=d\u{1B}\\".utf8), session: "Main")
        store.save()
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func onlyTheSessionsThatRunAreKept() throws {
        let folder = Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = TmuxImageStore(folder: folder)
        store.record(Self.image, session: "Main")
        store.record(Self.image, session: "a/b")
        store.save()
        store.keep(only: ["Main"])
        #expect(store.replay(session: "a/b").isEmpty)
        #expect(TmuxImageStore(folder: folder).replay(session: "Main") == Self.image)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["Main.kitty"])
    }

    @Test func withNoFolderTheyAreKeptWhileTheAppRuns() {
        let store = TmuxImageStore(folder: nil)
        store.record(Self.image, session: "Main")
        store.save()
        #expect(store.replay(session: "Main") == Self.image)
    }
}
