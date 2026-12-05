import Foundation
import Testing

@testable import ElabravaCore

@Suite struct ConfigStateTests {
    let path = "/tmp/elabrava-test/config.toml"

    @Test func aChangeIsApplied() {
        var state = ConfigState(.text("[font]\nsize = 14.0\n"), path: path, environment: [:])
        #expect(state.problem == nil)
        #expect(state.reload(.text("[font]\nsize = 18.0\n")) == .applied)
        #expect(state.settings.fontSize == 18)
        #expect(state.reload(.text("[font]\nsize = 18.0 # bigger\n")) == .unchanged)
        // A file of comments only is every default.
        #expect(state.reload(.text("# defaults\n")) == .applied)
        #expect(state.settings == Settings(config: ConfigFile(text: "")))
    }

    @Test func aFileThatIsGoneOrEmptyKeepsTheSettings() {
        // A dangling link or a truncated file, for a moment or for good.
        var state = ConfigState(.text("[font]\nsize = 18.0\n"), path: path, environment: [:])
        guard case .refused(let problem, true) = state.reload(.missing) else {
            Issue.record("a file that is gone was taken")
            return
        }
        #expect(problem.contains("\(path) is gone"))
        #expect(state.settings.fontSize == 18)
        #expect(state.reload(.missing) == .refused(problem: problem, show: false))
        for empty in ["", "\n", "  \n\t\n"] {
            guard case .refused(let problem, _) = state.reload(.text(empty)) else {
                Issue.record("an empty file was taken")
                return
            }
            #expect(problem.contains("is empty"))
        }
        #expect(state.settings.fontSize == 18)
        // At launch there is nothing to keep: every default, and nothing to say.
        #expect(ConfigState(.missing, path: path, environment: [:]).problem == nil)
        #expect(ConfigState(.text(""), path: path, environment: [:]).settings == Settings(config: ConfigFile(text: "")))
    }

    @Test func aProblemKeepsTheSettingsAndIsSaidOnce() {
        var state = ConfigState(.text("[font]\nsize = 16.0\n"), path: path, environment: [:])
        guard case .refused(let problem, let show) = state.reload(.text("[font]\nsize = 600.0\n")) else {
            Issue.record("a size of 600 was taken")
            return
        }
        #expect(show)
        #expect(problem.contains("font.size"))
        #expect(problem.contains(path))
        #expect(state.settings.fontSize == 16)
        #expect(state.reload(.text("[font]\nsize = 600.0\n")) == .refused(problem: problem, show: false))
        // Asked for, it is said again.
        #expect(state.reload(.text("[font]\nsize = 600.0\n"), again: true) == .refused(problem: problem, show: true))
        // Fixed, then broken the same way: said again.
        #expect(state.reload(.text("[font]\nsize = 17.0\n")) == .applied)
        #expect(state.reload(.text("[font]\nsize = 600.0\n")) == .refused(problem: problem, show: true))
    }

    /// As in TOML: a key set twice is an error, and only white space or a
    /// comment follows a value or a header.
    @Test func aKeySetTwiceAndTextAfterAValueAreProblems() {
        let twice = ConfigFile(text: "[font]\nsize = 14.0\nsize = 16.0\n")
        #expect(twice.unreadable == ["line 3: size = 16.0 (set again)"])
        #expect(twice["font.size"] == nil)
        let after = ConfigFile(text: "[font] junk\nsize = 15.0\n[window]\npadding = 4 # mine\n")
        #expect(after.unreadable == ["line 1: [font] junk"])
        // A key under a header that cannot be read belongs to no section.
        #expect(after["font.size"] == nil && after.keys == [" size", "window.padding"])
        #expect(after["window.padding"] == .int(4))
        let quoted = ConfigFile(text: "[font]\nfamily = \"Maple\" Mono\nstyle = \"Medium\" # mine\n")
        #expect(quoted.unreadable == ["line 2: family = \"Maple\" Mono"])
        #expect(quoted["font.family"] == nil)
        #expect(quoted["font.style"] == .string("Medium"))
        let list = ConfigFile(text: "[font]\nfeatures = [\"calt\"] x\n[window] # mine\nblur = true\n")
        #expect(list.unreadable == ["line 2: features = [\"calt\"] x"])
        #expect(list["window.blur"] == .bool(true))
        #expect(ConfigFile(text: "[font]\nfamily = \"a\\tb\\nc\\\"d\"\n")["font.family"] == .string("a\tb\nc\"d"))
        // At launch the key set twice takes its default; later the file is refused.
        var state = ConfigState(.text("[font]\nsize = 15.0\nsize = 16.0\n"), path: path, environment: [:])
        #expect(state.settings.fontSize == Settings.defaults.fontSize)
        #expect(state.problem?.contains("line 3") == true)
        guard case .refused = state.reload(.text("[font]\nsize = 17.0\nsize = 17.0\n")) else {
            Issue.record("a key set twice was taken")
            return
        }
    }

    @Test func aLineThatCannotBeReadIsAProblem() {
        let text = "[font]\nsize = 14,5\nfamily = \"JetBrains\n[window]\npadding = 4\n"
        #expect(ConfigFile(text: text).unreadable == ["line 2: size = 14,5", "line 3: family = \"JetBrains"])
        #expect(ConfigFile(text: ConfigFile.template).unreadable.isEmpty)
        var state = ConfigState(.text(""), path: path, environment: [:])
        guard case .refused(let problem, _) = state.reload(.text(text)) else {
            Issue.record("a half-written file was taken")
            return
        }
        #expect(problem.contains("line 2"))
        #expect(state.settings.padding == Settings.defaults.padding)
        // At launch the lines' keys take their defaults, and the rest is taken.
        let launch = ConfigState(.text(text), path: path, environment: [:])
        #expect(launch.settings.padding == 4)
        #expect(launch.problem?.contains("line 3") == true)
    }

    @Test func aFileThatIsNotTextIsNeverTaken() {
        var state = ConfigState(.text("[window]\npadding = 4\n"), path: path, environment: [:])
        guard case .refused(let problem, true) = state.reload(.notText) else {
            Issue.record("a file that is not text was taken")
            return
        }
        #expect(problem.contains("UTF-8"))
        #expect(state.settings.padding == 4)
        #expect(ConfigState(.notText, path: path, environment: [:]).problem?.contains("defaults") == true)
    }

    @Test func theTextIsReadFromTheFile() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "elabrava-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "config.toml")
        #expect(ConfigText.read(url) == .missing)
        try Data("[font]\n".utf8).write(to: url)
        #expect(ConfigText.read(url) == .text("[font]\n"))
        try Data([0xff, 0xfe, 0x00]).write(to: url)
        #expect(ConfigText.read(url) == .notText)
    }
}
