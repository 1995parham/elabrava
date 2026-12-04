import Foundation
import Testing

@testable import ElabravaCore

@Suite struct ClipboardTests {
    private let allow = Clipboard.Options(write: .allow, read: .allow, copyOnSelect: false, notice: false)

    private func text(_ string: String, mime: String = "text/plain") -> [Clipboard.Content] {
        [Clipboard.Content(mime: mime, data: Data(string.utf8))]
    }

    /// OSC 52 with `payload` in base64, ended by BEL.
    private func osc52(_ kind: String, _ payload: String) -> String {
        "\u{1b}]52;\(kind);\(Data(payload.utf8).base64EncodedString())\u{07}"
    }

    // MARK: The rules

    @Test func aWriteOfTextIsTaken() {
        #expect(Clipboard.write(text("hola سلام"), to: .standard, options: allow) == .set("hola سلام"))
        #expect(Clipboard.write(text("x", mime: "UTF8_STRING"), to: .standard, options: allow) == .set("x"))
        #expect(Clipboard.write([], to: .standard, options: allow) == .clear)
    }

    @Test func aWriteIsRefusedByTheSettingsTheLocationOrItsData() {
        var deny = allow
        deny.write = .deny
        #expect(Clipboard.write(text("x"), to: .standard, options: deny) == .refused(.denied))
        #expect(Clipboard.write([], to: .standard, options: deny) == .refused(.denied))
        #expect(Clipboard.write(text("x"), to: .selection, options: allow) == .refused(.unsupported))
        #expect(Clipboard.write(text("x"), to: .primary, options: allow) == .refused(.unsupported))
        #expect(Clipboard.write(text("x", mime: "image/png"), to: .standard, options: allow) == .refused(.unsupported))
        let notUTF8 = [Clipboard.Content(mime: "text/plain", data: Data([0xff, 0xfe]))]
        #expect(Clipboard.write(notUTF8, to: .standard, options: allow) == .refused(.invalid))
    }

    @Test func theSizeLimitIsOneMebibyte() {
        let most = String(repeating: "a", count: Clipboard.maxBytes)
        #expect(Clipboard.write(text(most), to: .standard, options: allow) == .set(most))
        #expect(Clipboard.write(text(most + "a"), to: .standard, options: allow) == .refused(.invalid))
        #expect(Clipboard.readable(most) == most)
        #expect(Clipboard.readable(most + "a") == nil)
        #expect(Clipboard.readable(nil) == nil)
    }

    @Test func aReadFollowsTheSettings() {
        var options = allow
        #expect(Clipboard.read(from: .standard, granted: false, options: options) == .serve)
        options.read = .ask
        #expect(Clipboard.read(from: .standard, granted: false, options: options) == .ask)
        options.read = .deny
        #expect(Clipboard.read(from: .standard, granted: false, options: options) == .refuse)
        // The person already pasted: served whatever the setting.
        #expect(Clipboard.read(from: .standard, granted: true, options: options) == .serve)
        #expect(Clipboard.read(from: .primary, granted: false, options: allow) == .refuse)
    }

    @Test func aHeldAnswerKeepsItsClipboardAndTerminator() throws {
        let bel = try #require(Clipboard.ReadRequest(emptyAnswer: Data("\u{1b}]52;c;\u{07}".utf8)))
        #expect(bel.answer("hi") == Data("\u{1b}]52;c;aGk=\u{07}".utf8))
        #expect(bel.answer(nil) == Data("\u{1b}]52;c;\u{07}".utf8))
        let st = try #require(Clipboard.ReadRequest(emptyAnswer: Data("\u{1b}]52;s;\u{1b}\\".utf8)))
        #expect(st.answer("hi") == Data("\u{1b}]52;s;aGk=\u{1b}\\".utf8))
        #expect(Clipboard.ReadRequest(emptyAnswer: Data("\u{1b}]5522;type=read:status=EPERM\u{1b}\\".utf8)) == nil)
        #expect(Clipboard.ReadRequest(emptyAnswer: Data()) == nil)
    }

    @Test func theNoticeCountsWhatThePersonSees() {
        #expect(Clipboard.notice(for: "a") == "Copied 1 character")
        #expect(Clipboard.notice(for: "سلام 👍🏽") == "Copied 6 characters")
        #expect(Clipboard.notice(for: "") == "Copied 0 characters")
    }

    // MARK: Through libghostty-vt

    @Test func osc52PutsTextOnThePasteboard() {
        let terminal = Terminal(columns: 20, rows: 3)
        var copied: [String?] = []
        terminal.onCopy = { copied.append($0) }
        terminal.write(osc52("c", "hola سلام"))
        // tmux leaves the clipboard's letter out.
        terminal.write(osc52("", "tmux"))
        // An empty payload empties the clipboard.
        terminal.write("\u{1b}]52;c;\u{1b}\\")
        // X11's selection is not the pasteboard.
        terminal.write(osc52("p", "primary"))
        #expect(copied == ["hola سلام", "tmux", nil])
    }

    @Test func aDeniedOrTooLargeWriteDoesNotReachThePasteboard() {
        let terminal = Terminal(columns: 20, rows: 3)
        var copied: [String?] = []
        terminal.onCopy = { copied.append($0) }
        terminal.write(osc52("c", String(repeating: "a", count: Clipboard.maxBytes + 1)))
        terminal.clipboard.write = .deny
        terminal.write(osc52("c", "no"))
        #expect(copied.isEmpty)
    }

    @Test func anAllowedReadAnswersAtOnce() {
        let terminal = Terminal(columns: 20, rows: 3)
        var replies = Data()
        terminal.onReply = { replies.append($0) }
        terminal.readPasteboard = { "hi" }
        terminal.clipboard.read = .allow
        terminal.write("\u{1b}]52;c;?\u{07}")
        #expect(replies == Data("\u{1b}]52;c;aGk=\u{07}".utf8))
    }

    @Test func aDeniedReadAnswersEmpty() {
        let terminal = Terminal(columns: 20, rows: 3)
        var replies = Data()
        terminal.onReply = { replies.append($0) }
        terminal.readPasteboard = { "secret" }
        #expect(terminal.clipboard.read == .deny)
        terminal.write("\u{1b}]52;c;?\u{1b}\\")
        #expect(replies == Data("\u{1b}]52;c;\u{1b}\\".utf8))
    }

    @Test func anAskedReadWaitsForThePerson() throws {
        let terminal = Terminal(columns: 20, rows: 3)
        var replies = Data()
        var asked: [Clipboard.ReadRequest] = []
        terminal.onReply = { replies.append($0) }
        terminal.readPasteboard = { "secret" }
        terminal.onClipboardRead = { asked.append($0) }
        terminal.clipboard.read = .ask
        terminal.write("\u{1b}]52;c;?\u{07}")
        // Nothing reaches the program until the person decides.
        #expect(replies.isEmpty)
        let request = try #require(asked.first)
        #expect(request.answer("ok") == Data("\u{1b}]52;c;b2s=\u{07}".utf8))
        // Other answers pass as before.
        terminal.write("\u{1b}[6n")
        #expect(replies == Data("\u{1b}[1;1R".utf8))
    }

    @Test func anAskedReadWithNoOneToAskAnswersEmpty() {
        let terminal = Terminal(columns: 20, rows: 3)
        var replies = Data()
        terminal.onReply = { replies.append($0) }
        terminal.clipboard.read = .ask
        terminal.write("\u{1b}]52;c;?\u{07}")
        #expect(replies == Data("\u{1b}]52;c;\u{07}".utf8))
    }

    // MARK: The settings

    @Test func theClipboardSettingsAreRead() {
        let settings = Settings(
            config: ConfigFile(
                text: """
                    [clipboard]
                    write = "deny"
                    read = "ask"
                    copy_on_select = true
                    notice = true
                    """))
        #expect(settings.clipboard == Clipboard.Options(write: .deny, read: .ask, copyOnSelect: true, notice: true))
        #expect(settings.refused.isEmpty)
        // A write takes only "allow" or "deny".
        let ask = Settings(config: ConfigFile(text: "[clipboard]\nwrite = \"ask\"\nread = \"maybe\"\n"))
        #expect(ask.clipboard == Settings.defaults.clipboard)
        #expect(ask.refused == ["clipboard.write", "clipboard.read"])
    }

    @Test func pasteProtectionIsOnByDefault() {
        #expect(Settings.standard.clipboard.pasteProtection)
        #expect(!Settings(config: ConfigFile(text: "[clipboard]\npaste_protection = false\n")).clipboard.pasteProtection)
        let wrong = Settings(config: ConfigFile(text: "[clipboard]\npaste_protection = \"no\"\n"))
        #expect(wrong.clipboard.pasteProtection)
        #expect(wrong.refused == ["clipboard.paste_protection"])
    }
}
