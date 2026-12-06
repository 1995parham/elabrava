import AppKit
import ElabravaCore
import Testing

@testable import ElabravaUI

/// Elabrava › Install Claude Code Plugin…: the check mark and the install,
/// with a recorder in place of `claude` and of the alert.
@MainActor @Suite struct ClaudePluginInstallerTests {
    init() { _ = NSApplication.shared }

    /// The commands asked for, each answered from `answers`.
    final class Claude: @unchecked Sendable {
        private let lock = NSLock()
        private var asked: [String] = []
        var answers: [String: (status: Int32, output: String, error: String)] = [:]

        var commands: [String] { lock.withLock { asked } }

        func run(_ command: String) -> (status: Int32, output: String, error: String)? {
            lock.withLock {
                asked.append(command)
                return answers[command]
            }
        }
    }

    private func settle(until done: () -> Bool) async throws {
        for _ in 0..<300 where !done() { try await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func theItemIsCheckedOnceClaudeCodeHasThePlugin() async throws {
        let claude = Claude()
        claude.answers[ClaudeCodePlugin.listCommand] = (0, #"[{"id":"elabrava-status@elabrava","enabled":true}]"#, "")
        let installer = ClaudePluginInstaller(environment: [:])
        installer.run = { claude.run($0) }
        var clock = Date(timeIntervalSince1970: 1000)
        installer.now = { clock }
        let item = NSMenuItem(title: "Install Claude Code Plugin…", action: nil, keyEquivalent: "")
        #expect(installer.validate(item))
        #expect(item.state == .off)
        // The open item takes the answer.
        try await settle { item.state == .on }
        #expect(item.state == .on)
        // A fresh answer is used again; an old one is asked again.
        _ = installer.validate(item)
        #expect(claude.commands == [ClaudeCodePlugin.listCommand])
        clock += ClaudePluginInstaller.fresh + 1
        _ = installer.validate(item)
        try await settle { claude.commands.count == 2 }
        #expect(claude.commands.count == 2)
    }

    @Test func theInstallRunsOnceAndSaysHowItWent() async throws {
        let claude = Claude()
        claude.answers[ClaudeCodePlugin.listCommand] = (0, "[]", "")
        claude.answers[ClaudeCodePlugin.installCommand] = (0, #"{"outcome":"ok","message":"Installed"}"#, "")
        let installer = ClaudePluginInstaller(environment: [:])
        installer.run = { claude.run($0) }
        var shown: [ClaudeCodePlugin.Outcome] = []
        installer.show = { shown.append($0) }
        installer.install()
        installer.install()
        let item = NSMenuItem()
        // Not while it runs.
        #expect(!installer.validate(item) || !shown.isEmpty)
        try await settle { !shown.isEmpty }
        #expect(shown == [.init(ok: true, message: "Installed")])
        #expect(claude.commands.filter { $0 == ClaudeCodePlugin.installCommand }.count == 1)
        #expect(installer.validate(item))
    }

    @Test func noAnswerIsAFailure() async throws {
        let claude = Claude()
        let installer = ClaudePluginInstaller(environment: [:])
        installer.run = { claude.run($0) }
        var shown: [ClaudeCodePlugin.Outcome] = []
        installer.show = { shown.append($0) }
        installer.install()
        try await settle { !shown.isEmpty }
        #expect(shown == [.init(ok: false, message: "claude did not answer in time.")])
        try await settle { installer.state == .unknown && claude.commands.count == 2 }
        #expect(installer.state == .unknown)
    }

    @Test func theAppMenuHasTheItem() {
        let items = ElabravaApp.menu().items.first?.submenu?.items ?? []
        #expect(items.contains { $0.action == #selector(ElabravaApp.installClaudeCodePlugin(_:)) })
    }
}
