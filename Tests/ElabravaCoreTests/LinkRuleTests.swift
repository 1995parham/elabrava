import Foundation
import Testing

@testable import ElabravaCore

/// `[links] rules` (`LinkRule`, `docs/specs/links.md`): text that names an
/// issue or a ticket becomes a link to the URL its rule builds.
@Suite struct LinkRuleTests {
    private func rule(_ line: String) throws -> LinkRule { try LinkRule.parse(line).get() }

    private func links(_ text: String, _ rules: [LinkRule]) -> [Link] {
        Links.find(rows: [text.map { LinkCell(String($0)) }], wraps: [false], rules: rules)
    }

    // MARK: Reading a rule

    @Test func aRuleIsAPatternThenAURLTemplate() throws {
        let issue = try rule(#"(?i)infrastructure #(\d+) https://github.com/acme/infrastructure/issues/$1"#)
        #expect(issue.pattern == #"(?i)infrastructure #(\d+)"#)
        #expect(issue.template == "https://github.com/acme/infrastructure/issues/$1")
        #expect(try rule("  OPS-\\d+   http://tickets.example/$0  ").template == "http://tickets.example/$0")
    }

    @Test func aBrokenRuleIsRefusedWithWhy() {
        let problem = { (line: String) -> String? in
            if case .failure(let problem) = LinkRule.parse(line) { return problem.message }
            return nil
        }
        #expect(problem("https://example.com/$1") == #""https://example.com/$1" needs a pattern, a space and a URL"#)
        #expect(problem("x(\\d+) ftp://example.com/$1") == #""ftp://example.com/$1" is not an http or https URL"#)
        #expect(problem("x(\\d+) javascript:alert($1)") == #""javascript:alert($1)" is not an http or https URL"#)
        #expect(problem("x(\\d+ https://example.com/$1") == #""x(\d+" is not a regular expression"#)
        #expect(problem("x* https://example.com/") == #""x*" matches empty text"#)
        guard case .failure(let list) = LinkRule.rules(["a https://a.example", "b ftp://b"]) else {
            Issue.record("a broken second rule passed")
            return
        }
        #expect(list.message == #"rule 2: "ftp://b" is not an http or https URL"#)
    }

    @Test func theSettingsReadTheRulesAndRefuseABrokenOne() {
        let settings = Settings(
            config: ConfigFile(
                text: #"""
                    [links]
                    rules = ['infrastructure #(\d+) https://github.com/acme/infrastructure/issues/$1', "OPS-\\d+ https://t.example/$0"]
                    """#))
        #expect(settings.refused.isEmpty)
        #expect(settings.linkRules.map(\.pattern) == [#"infrastructure #(\d+)"#, #"OPS-\d+"#])
        #expect(Settings.standard.linkRules.isEmpty)
        let broken = Settings(config: ConfigFile(text: "[links]\nrules = [\"x ftp://x\"]\n"))
        #expect(broken.refused == [#"links.rules (rule 1: "ftp://x" is not an http or https URL)"#])
        #expect(broken.linkRules.isEmpty)
        #expect(Settings(config: ConfigFile(text: "[links]\nrules = 3\n")).refused == ["links.rules"])
    }

    @Test func aLiteralStringKeepsItsBackslashes() {
        let config = ConfigFile(
            text: #"""
                [links]
                editor = 'nvim \d #not a comment'  # a comment
                rules = ['a\d+ https://a.example/$0', "b\\d https://b.example/$0"]
                """#)
        #expect(config.string("links.editor") == #"nvim \d #not a comment"#)
        #expect(config.strings("links.rules") == [#"a\d+ https://a.example/$0"#, #"b\d https://b.example/$0"#])
        #expect(ConfigFile(text: "[a]\nb = 'open\n").unreadable == ["line 2: b = 'open"])
    }

    // MARK: The URL

    @Test func theGroupsFillTheTemplateEncoded() throws {
        let both = try rule(#"\b([\w.-]+/[\w.-]+)#(\d+)\b https://github.com/$1/issues/$2"#)
        #expect(
            links("merged rahacloud/hatchup-infrastructure#49 today", [both]).map(\.url) == [
                "https://github.com/rahacloud/hatchup-infrastructure/issues/49"
            ])
        // A group's space, `?` and `#` are encoded, so they cannot change what the URL names.
        let ticket = try rule(#"ask:(.+) https://example.com/q/$1?all=1"#)
        #expect(links("ask:a b?c#d", [ticket]).map(\.url) == ["https://example.com/q/a%20b%3Fc%23d?all=1"])
        // $0 is the match, $$ a dollar sign, a group that took no part nothing, and $x itself.
        let rest = try rule(#"T-(\d+)(x)? https://t.example/$0/$$/$2/$x"#)
        #expect(links("T-7", [rest]).map(\.url) == ["https://t.example/T-7/$//$x"])
    }

    // MARK: Finding

    @Test func aMatchIsALinkWithItsCells() throws {
        let issue = try rule(#"(?i)infrastructure #(\d+) https://github.com/acme/infrastructure/issues/$1"#)
        let found = links("see Infrastructure #49 now", [issue])
        #expect(found.count == 1)
        #expect(found.first?.text == "Infrastructure #49")
        #expect(found.first?.spans == [Link.Span(row: 0, columns: 4...21)])
        #expect(found.first?.isHyperlink == false)
        #expect(
            found.first.flatMap { Links.target($0.url) }
                == .open(URL(string: "https://github.com/acme/infrastructure/issues/49")!))
        #expect(links("see Infrastructure #49 now", []).isEmpty)
    }

    @Test func aURLWinsOverARuleAndTheFirstRuleWinsOverTheNext() throws {
        let number = try rule(#"#(\d+) https://n.example/$1"#)
        #expect(links("https://example.com/#12", [number]).map(\.url) == ["https://example.com/#12"])
        let first = try rule(#"OPS-(\d+) https://first.example/$1"#)
        let second = try rule(#"[A-Z]+-\d+ https://second.example/$0"#)
        #expect(
            links("OPS-3 and WEB-4", [first, second]).map(\.url) == ["https://first.example/3", "https://second.example/WEB-4"])
    }

    @Test func aMatchOverAWrappedLineIsOneLink() throws {
        let issue = try rule(#"infrastructure #(\d+) https://i.example/$1"#)
        let rows = ["see infrastr", "ucture #49 x"].map { $0.map { LinkCell(String($0)) } }
        let found = Links.find(rows: rows, wraps: [true, false], rules: [issue])
        #expect(found.map(\.url) == ["https://i.example/49"])
        #expect(found.first?.spans == [Link.Span(row: 0, columns: 4...11), Link.Span(row: 1, columns: 0...9)])
    }

    @Test func aHintOpensARulesURL() throws {
        let issue = try rule(#"infrastructure #(\d+) https://i.example/$1"#)
        let hints = Hints.find(rows: ["fix infrastructure #49".map { LinkCell(String($0)) }], wraps: [false], rules: [issue])
        #expect(hints.map(\.kind) == [.url])
        #expect(hints.first?.url == "https://i.example/49")
        #expect(
            hints.first.map { Hints.action(for: $0, open: true, editor: nil, folder: nil) }
                == .open(.open(URL(string: "https://i.example/49")!)))
    }

    @Test func copyingARulesHintGivesItsURL() throws {
        let issue = try rule(#"infrastructure #(\d+) https://i.example/$1"#)
        let hint = try #require(
            Hints.find(rows: ["infrastructure #49".map { LinkCell(String($0)) }], wraps: [false], rules: [issue]).first)
        #expect(Hints.action(for: hint, open: false, editor: nil, folder: nil) == .copy("https://i.example/49"))
    }

    @Test func theTerminalUnderlinesWhatItsRulesFind() throws {
        let terminal = Terminal(columns: 40, rows: 3)
        terminal.write("PR infrastructure #49 merged")
        #expect(terminal.links().isEmpty)
        terminal.linkRules = [try rule(#"infrastructure #(\d+) https://i.example/$1"#)]
        #expect(terminal.links().map(\.url) == ["https://i.example/49"])
        #expect(terminal.link(at: GridLocation(x: 5.5, y: 0.5))?.url == "https://i.example/49")
    }
}
