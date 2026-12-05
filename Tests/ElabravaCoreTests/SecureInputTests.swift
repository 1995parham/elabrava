import Darwin
import Foundation
import Testing

@testable import ElabravaCore

@Suite struct SecureInputTests {
    @Test func aPasswordPromptHasNoEchoButReadsLines() {
        let canonical = tcflag_t(ICANON | ISIG | IEXTEN)
        // sudo and ssh: echo off, ECHONL on, canonical.
        #expect(SecureInput.isPasswordPrompt(localModes: canonical | tcflag_t(ECHONL)))
        // The shell at work: echo on.
        #expect(!SecureInput.isPasswordPrompt(localModes: canonical | tcflag_t(ECHO | ECHOE | ECHOK)))
        // zsh's line editor, vim, less: raw, neither echo nor canonical.
        #expect(!SecureInput.isPasswordPrompt(localModes: tcflag_t(ISIG)))
        #expect(!SecureInput.isPasswordPrompt(localModes: 0))
    }

    @Test func aTabWantsItWhenTurnedOnOrAtAPrompt() {
        #expect(SecureInput.wanted(manual: true, hasKeys: true, automatic: false, passwordPrompt: false))
        // The person's choice locks only the tab with the keys.
        #expect(!SecureInput.wanted(manual: true, hasKeys: false, automatic: false, passwordPrompt: false))
        #expect(!SecureInput.wanted(manual: true, hasKeys: false, automatic: true, passwordPrompt: false))
        // A prompt locks its tab, with the keys or behind.
        #expect(SecureInput.wanted(manual: false, hasKeys: true, automatic: true, passwordPrompt: true))
        #expect(SecureInput.wanted(manual: false, hasKeys: false, automatic: true, passwordPrompt: true))
        #expect(SecureInput.wanted(manual: true, hasKeys: false, automatic: true, passwordPrompt: true))
        #expect(!SecureInput.wanted(manual: false, hasKeys: true, automatic: false, passwordPrompt: true))
        #expect(!SecureInput.wanted(manual: false, hasKeys: true, automatic: true, passwordPrompt: false))
    }

    @Test func aLineEndsThePrompt() {
        #expect(SecureInput.endsLine(Data("secret\r".utf8)))
        #expect(SecureInput.endsLine(Data("\n".utf8)))
        #expect(!SecureInput.endsLine(Data("secret".utf8)))
        #expect(!SecureInput.endsLine(Data()))
    }

    /// One enable at most, each with its disable: the count macOS keeps for
    /// the process never grows past one.
    @Test func theCallsAreBalanced() {
        var secure = SecureInput()
        #expect(secure.update(wanted: true, appActive: true) == .enable)
        #expect(secure.update(wanted: true, appActive: true) == nil)
        #expect(secure.isOn)
        // The app goes behind, then comes back, as in Terminal.
        #expect(secure.update(wanted: true, appActive: false) == .disable)
        #expect(secure.update(wanted: true, appActive: false) == nil)
        #expect(secure.update(wanted: true, appActive: true) == .enable)
        #expect(secure.update(wanted: false, appActive: true) == .disable)
        #expect(!secure.isOn)
        // An inactive app never takes it.
        #expect(secure.update(wanted: true, appActive: false) == nil)
        #expect(secure.stop() == nil)
        _ = secure.update(wanted: true, appActive: true)
        #expect(secure.stop() == .disable)
        #expect(!secure.isOn)
    }

    @Test func theLockLeadsTheTitle() {
        #expect(SecureInput.title("sudo", secure: true) == "🔒 sudo")
        #expect(SecureInput.title("sudo", secure: false) == "sudo")
    }

    /// A saved or closed tab keeps its title without the lock, which would
    /// lie once secure input is off.
    @Test func aKeptTitleHasNoLock() {
        #expect(SecureInput.withoutLock(SecureInput.title("sudo ls", secure: true)) == "sudo ls")
        #expect(SecureInput.withoutLock("zsh") == "zsh")
        #expect(SecureInput.withoutLock("🔒") == "🔒")
    }

    /// A program's own lock never reaches the title, with secure input or
    /// without, so the kept title is the program's text.
    @Test func aProgramsLockIsNotShown() {
        let program = Tabs.title("🔒 sudo")
        #expect(SecureInput.title(program, secure: false) == "sudo")
        #expect(SecureInput.title(program, secure: true) == "🔒 sudo")
        #expect(SecureInput.withoutLock(SecureInput.title(program, secure: true)) == "sudo")
    }

    @Test func theConfigSetsBoth() {
        #expect(Settings.defaults.security == SecureInput.Options(manual: false, automatic: true))
        let settings = Settings(config: ConfigFile(text: "[security]\nsecure_input = true\nauto_secure_input = false\n"))
        #expect(settings.security == SecureInput.Options(manual: true, automatic: false))
        #expect(settings.refused.isEmpty)
        #expect(Settings(config: ConfigFile(text: "[security]\nsecure_input = \"yes\"\n")).refused == ["security.secure_input"])
    }
}
