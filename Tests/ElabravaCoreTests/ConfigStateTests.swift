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
        // A file that went away is every default.
        #expect(state.reload(.missing) == .applied)
        #expect(state.settings == Settings(config: ConfigFile(text: "")))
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
