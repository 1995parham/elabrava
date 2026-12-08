import Foundation
import Testing

@testable import ElabravaCore

/// The watch runs on the main queue, which the main actor's test gives up
/// while it waits.
@MainActor
@Suite(.serialized) struct ConfigWatchTests {
    /// A folder of its own, and a count of the watch's calls.
    final class Fixture {
        let folder = FileManager.default.temporaryDirectory.appending(path: "elabrava-watch-\(UUID().uuidString)")
        var changes = 0

        init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        deinit { try? FileManager.default.removeItem(at: folder) }

        func write(_ text: String, to url: URL) throws { try Data(text.utf8).write(to: url) }

        /// Waits until the watch was called `count` times, or ten seconds: a
        /// busy CI runner took more than two (2026-12-03).
        func wait(for count: Int) async throws {
            for _ in 0..<200 where changes < count { try await Task.sleep(for: .milliseconds(50)) }
        }
    }

    @Test func aWriteInPlaceAndAReplacedFileAreSeen() async throws {
        let fixture = try Fixture()
        let url = fixture.folder.appending(path: "config.toml")
        try fixture.write("[font]\nsize = 14.0\n", to: url)
        let watch = ConfigWatch(url: url, delay: .milliseconds(20)) { fixture.changes += 1 }
        defer { watch.stop() }

        // In place, as `echo >>` writes.
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("# more\n".utf8))
        try handle.close()
        try await fixture.wait(for: 1)
        #expect(fixture.changes == 1)

        // A new file renamed over the old one, as editors save.
        let temporary = fixture.folder.appending(path: ".config.toml.swp")
        try fixture.write("[font]\nsize = 16.0\n", to: temporary)
        _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
        try await fixture.wait(for: 2)
        #expect(fixture.changes == 2)

        // The same text again, and another file of the folder: no change.
        try fixture.write("[font]\nsize = 16.0\n", to: url)
        try fixture.write("x", to: fixture.folder.appending(path: "other.txt"))
        try await Task.sleep(for: .milliseconds(300))
        #expect(fixture.changes == 2)
    }

    @Test func aLinkIsFollowedToItsFolder() async throws {
        let fixture = try Fixture()
        let dotfiles = fixture.folder.appending(path: "dotfiles")
        let config = fixture.folder.appending(path: "config")
        try FileManager.default.createDirectory(at: dotfiles, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
        let target = dotfiles.appending(path: "elabrava.toml")
        try fixture.write("[window]\npadding = 4\n", to: target)
        let url = config.appending(path: "config.toml")
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: target)
        let watch = ConfigWatch(url: url, delay: .milliseconds(20)) { fixture.changes += 1 }
        defer { watch.stop() }
        #expect(watch.paths.count == 3)

        // The editor replaces the file in the dotfiles folder, twice.
        for padding in [8, 9] {
            let temporary = dotfiles.appending(path: "elabrava.toml.new")
            try fixture.write("[window]\npadding = \(padding)\n", to: temporary)
            _ = try FileManager.default.replaceItemAt(target, withItemAt: temporary)
            try await fixture.wait(for: padding - 7)
        }
        #expect(fixture.changes == 2)
    }

    @Test func aFileThatComesLaterIsSeen() async throws {
        let fixture = try Fixture()
        let url = fixture.folder.appending(path: "elabrava/config.toml")
        let watch = ConfigWatch(url: url, delay: .milliseconds(20)) { fixture.changes += 1 }
        defer { watch.stop() }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try await Task.sleep(for: .milliseconds(100))
        try fixture.write("[window]\npadding = 4\n", to: url)
        try await fixture.wait(for: 1)
        #expect(fixture.changes == 1)
    }

    @Test func aThemeFileItFollowsIsSeen() async throws {
        let fixture = try Fixture()
        let url = fixture.folder.appending(path: "config.toml")
        try fixture.write("[theme]\nname = \"Sea\"\n", to: url)
        let themes = fixture.folder.appending(path: "themes")
        let theme = themes.appending(path: "Sea")
        let watch = ConfigWatch(url: url, delay: .milliseconds(20)) { fixture.changes += 1 }
        defer { watch.stop() }
        // The theme's folder is not there yet: the one above it is watched.
        watch.follow([theme])
        #expect(watch.paths == [fixture.folder.path, url.path, theme.path])
        try FileManager.default.createDirectory(at: themes, withIntermediateDirectories: true)
        try await Task.sleep(for: .milliseconds(100))
        try fixture.write("background = #000001\n", to: theme)
        try await fixture.wait(for: 1)
        #expect(fixture.changes == 1)

        // An editor's save of the theme.
        let temporary = themes.appending(path: ".Sea.swp")
        try fixture.write("background = #000002\n", to: temporary)
        _ = try FileManager.default.replaceItemAt(theme, withItemAt: temporary)
        try await fixture.wait(for: 2)
        #expect(fixture.changes == 2)

        // Following the same files again measures nothing new; another theme
        // stops the watch of this one.
        watch.follow([theme])
        watch.follow([])
        try fixture.write("background = #000003\n", to: theme)
        try await Task.sleep(for: .milliseconds(300))
        #expect(fixture.changes == 2)
    }
}
