import Foundation
import Testing

@testable import ElabravaCore

/// `[tab_colors]`: the rules, their patterns, the pick of a colour, the
/// title's square and a program's OSC 6.
@Suite struct TabColorsTests {
    private let home = "/Users/someone"
    private let red = RGB(hex: "#e5484d")!
    private let orange = RGB(hex: "#fd9720")!

    private func rule(_ text: String) throws -> TabColors.Rule { try TabColors.Rule(text) }

    private func color(_ rules: [String], _ subject: TabColors.Subject, theme: Theme = .night) throws -> RGB? {
        let options = TabColors.Options(rules: try TabColors.rules(rules).get())
        return TabColors.color(options, subject: subject, chosen: nil, program: nil, theme: theme, home: home)
    }

    @Test func aRuleIsAKindAPatternAndAColour() throws {
        #expect(
            try rule("host:prod-* #e5484d") == TabColors.Rule(kind: .host, pattern: "prod-*", color: .rgb(red)))
        #expect(try rule("  Session:Main   #FD9720 ") == TabColors.Rule(kind: .session, pattern: "Main", color: .rgb(orange)))
        // The colour is the last word, so a title's pattern may hold spaces.
        #expect(try rule("title:*make test* red") == TabColors.Rule(kind: .title, pattern: "*make test*", color: .palette(1)))
        // A pattern may hold a colon.
        #expect(try rule("folder:~/a:b/** bright-blue").pattern == "~/a:b/**")
        #expect(try rule("folder:~/a:b/** bright-blue").color == .palette(12))
        #expect(try rule("host:db #f80").color == .rgb(RGB(hex: "#ff8800")!))
    }

    @Test func aRuleThatCannotBeReadSaysWhy() {
        func problem(_ text: String) -> String? {
            do {
                _ = try TabColors.Rule(text)
                return nil
            } catch {
                return error.message
            }
        }
        #expect(problem("host:prod-*") == "a rule is \"kind:pattern colour\"")
        #expect(problem("prod-* red") == "a rule is \"kind:pattern colour\"")
        #expect(problem("hots:prod red") == "the kind is host, session, folder or title")
        #expect(problem("host: red") == "the pattern is empty")
        #expect(problem("") == "a rule is \"kind:pattern colour\"")
        #expect(problem("host:prod orange")?.hasPrefix("the colour is") == true)
        #expect(problem("host:prod #12345")?.hasPrefix("the colour is") == true)
        #expect(problem("host:prod #gggggg")?.hasPrefix("the colour is") == true)
        #expect(
            TabColors.rules(["host:a red", "hots:b red"])
                == .failure(TabColors.Problem("rule 2, \"hots:b red\": the kind is host, session, folder or title")))
    }

    @Test func aPatternIgnoresCase() throws {
        #expect(try color(["host:PROD-* red"], .init(hosts: ["prod-db"])) == Theme.night.palette[1])
        #expect(try color(["session:main red"], .init(session: "Main")) != nil)
        #expect(try color(["title:*VIM* red"], .init(title: "nvim notes")) != nil)
        #expect(try color(["title:vim red"], .init(title: "nvim")) == nil)
    }

    @Test func persianNamesMatch() throws {
        #expect(try color(["session:کار* green"], .init(session: "کار‌ها")) != nil)
        #expect(try color(["session:کار green"], .init(session: "کار‌ها")) == nil)
        #expect(try color(["title:?ردا red"], .init(title: "فردا")) != nil)
        #expect(try color(["folder:~/پروژه/** blue"], .init(folder: "/Users/someone/پروژه/الف")) != nil)
    }

    @Test func aFolderPatternStaysInItsFolderUnlessItHasTwoStars() throws {
        let work = "/Users/someone/work"
        #expect(try color(["folder:~/work blue"], .init(folder: work)) != nil)
        #expect(try color(["folder:~/work/ blue"], .init(folder: work + "/")) != nil)
        #expect(try color(["folder:~/work blue"], .init(folder: work + "/app")) == nil)
        #expect(try color(["folder:~/work/* blue"], .init(folder: work + "/app")) != nil)
        #expect(try color(["folder:~/work/* blue"], .init(folder: work + "/app/src")) == nil)
        #expect(try color(["folder:~/work/* blue"], .init(folder: work)) == nil)
        #expect(try color(["folder:~/work/** blue"], .init(folder: work + "/app/src")) != nil)
        // `/**` at the end is the folder too.
        #expect(try color(["folder:~/work/** blue"], .init(folder: work)) != nil)
        #expect(try color(["folder:~/work/** blue"], .init(folder: "/Users/someone/workshop")) == nil)
        #expect(try color(["folder:**/node_modules/** blue"], .init(folder: work + "/app/node_modules/x")) != nil)
        #expect(try color(["folder:/tmp/?? blue"], .init(folder: "/tmp/ab")) != nil)
        #expect(try color(["folder:/tmp/?? blue"], .init(folder: "/tmp/a/")) == nil)
        #expect(try color(["folder:~ blue"], .init(folder: "/Users/someone")) != nil)
        // `~` is the home folder only at the start.
        #expect(try color(["folder:/a/~ blue"], .init(folder: "/a/~")) != nil)
        #expect(try color(["folder:/ blue"], .init(folder: "/")) != nil)
    }

    @Test func outsideAFolderAStarCrossesSlashes() throws {
        #expect(try color(["title:*vim* red"], .init(title: "~/notes/vim/a")) != nil)
        #expect(try color(["session:a/* red"], .init(session: "a/b/c")) != nil)
    }

    @Test func aHostRuleMatchesAnyHostOfTheTab() throws {
        #expect(try color(["host:prod-* red"], .init(hosts: ["web1", "prod-1"])) != nil)
        #expect(try color(["host:prod-* red"], .init(hosts: [])) == nil)
    }

    @Test func nothingMatchesWhatTheTabDoesNotHave() throws {
        #expect(try color(["session:* red"], .init()) == nil)
        #expect(try color(["folder:** red"], .init()) == nil)
        // An empty title is no title.
        #expect(try color(["title:* red"], .init(title: "")) == nil)
        #expect(try color(["title:* red"], .init(title: "zsh")) != nil)
    }

    @Test func theFirstRuleThatMatchesWins() throws {
        let subject = TabColors.Subject(session: "Main", hosts: ["prod-1"], folder: "/Users/someone/work")
        let rules = ["host:prod-* #e5484d", "session:Main #fd9720", "folder:~/work/** blue"]
        #expect(try color(rules, subject) == red)
        #expect(try color(Array(rules.dropFirst()), subject) == orange)
        #expect(try color(Array(rules.reversed()), subject) == Theme.night.palette[4])
    }

    @Test func aThemesColourFollowsTheTheme() throws {
        let subject = TabColors.Subject(session: "Main")
        #expect(try color(["session:Main red"], subject, theme: .night) == Theme.night.palette[1])
        #expect(try color(["session:Main red"], subject, theme: .day) == Theme.day.palette[1])
        #expect(try color(["session:Main bright-white"], subject, theme: .day) == Theme.day.palette[15])
    }

    @Test func theChosenColourThenTheRulesThenTheProgram() throws {
        let options = TabColors.Options(rules: try TabColors.rules(["session:Main #fd9720"]).get())
        let main = TabColors.Subject(session: "Main")
        let program = RGB(hex: "#00ff00")!
        func pick(_ options: TabColors.Options, _ subject: TabColors.Subject, chosen: TabColors.Color?) -> RGB? {
            TabColors.color(options, subject: subject, chosen: chosen, program: program, theme: .night, home: home)
        }
        #expect(pick(options, main, chosen: .rgb(red)) == red)
        #expect(pick(options, main, chosen: nil) == orange)
        #expect(pick(options, .init(session: "Other"), chosen: nil) == program)
        var off = options
        off.fromPrograms = false
        #expect(pick(off, .init(session: "Other"), chosen: nil) == nil)
        #expect(pick(off, .init(session: "Other"), chosen: .palette(2)) == Theme.night.palette[2])
    }

    @Test func theSettingsReadTheRules() throws {
        #expect(Settings.standard.tabColors == TabColors.Options())
        let settings = Settings(
            config: ConfigFile(
                text: """
                    [tab_colors]
                    rules = ["host:prod-* #e5484d", "session:Main #fd9720"]
                    style = "strip"
                    from_programs = false
                    icons = false
                    """))
        #expect(settings.refused.isEmpty)
        #expect(Settings.standard.tabColors.icons)
        #expect(!settings.tabColors.icons)
        #expect(settings.tabColors.rules.map(\.kind) == [.host, .session])
        #expect(settings.tabColors.style == .strip)
        #expect(!settings.tabColors.fromPrograms)
        // A rule that cannot be read refuses the key, with why.
        let broken = Settings(
            config: ConfigFile(text: "[tab_colors]\nrules = [\"host:a red\", \"host:b pink\"]\nstyle = \"tab\"\n"))
        #expect(broken.tabColors == TabColors.Options())
        #expect(
            broken.refused == [
                "tab_colors.rules (rule 2, \"host:b pink\": the colour is #rgb, #rrggbb or a name such as red or bright-blue)",
                "tab_colors.style",
            ])
        #expect(Settings(config: ConfigFile(text: "[tab_colors]\nrules = \"host:a red\"\n")).refused == ["tab_colors.rules"])
    }

    @Test func aChangeWithABrokenRuleIsRefusedWithWhy() {
        var state = ConfigState(.text("[tab_colors]\nrules = [\"host:a red\"]\n"), path: "config.toml", environment: [:])
        let change = state.reload(.text("[tab_colors]\nrules = [\"hots:a red\"]\n"))
        guard case .refused(let problem, true) = change else {
            Issue.record("refused: \(change)")
            return
        }
        #expect(problem.contains("rule 1, \"hots:a red\": the kind is host, session, folder or title"))
        #expect(state.settings.tabColors.rules.map(\.pattern) == ["a"])
    }

    @Test func theTitlesSquareIsTheNearestColour() {
        let marks = [
            "#e5484d": "🟥", "#fd9720": "🟧", "#f2c46d": "🟨", "#7cc28a": "🟩", "#3b82f6": "🟦", "#4fa3d9": "🟦",
            "#8b5cf6": "🟪", "#c983c9": "🟪", "#8b4513": "🟫", "#0b1a24": "⬛", "#fbf7ee": "⬜", "#ff0000": "🟥",
        ]
        for (hex, mark) in marks { #expect(TabColors.mark(for: RGB(hex: hex)!) == mark, "\(hex)") }
    }

    @Test func theSquareGoesBeforeTheTitleAndASessionDropsIt() {
        #expect(TabColors.title("make", mark: "🟥") == "🟥 make")
        #expect(TabColors.title("make", mark: nil) == "make")
        #expect(TabColors.withoutMark("🟥 make") == "make")
        #expect(TabColors.withoutMark("🟥make") == "🟥make")
        #expect(TabColors.withoutMark("make") == "make")
        // The lock goes first, so a session drops it, then the square.
        let shown = SecureInput.title(TabColors.title("sudo", mark: "🟦"), secure: true)
        #expect(TabColors.withoutMark(SecureInput.withoutLock(shown)) == "sudo")
    }

    @Test func iTerm2sOSC6IsRead() {
        typealias Report = TabColors.ProgramReport
        #expect(Report("6;1;bg;red;brightness;229") == .part(.red, 229))
        #expect(Report("6;1;bg;blue;brightness;0") == .part(.blue, 0))
        #expect(Report("6;1;bg;*;default") == .reset)
        #expect(Report("6;1;bg;red;brightness;256") == nil)
        #expect(Report("6;1;bg;pink;brightness;1") == nil)
        #expect(Report("6;1;fg;red;brightness;1") == nil)
        #expect(Report("6;1;bg;red;brightness") == nil)
        #expect(Report("7;1;bg;red;brightness;1") == nil)
        #expect(Report.part(.green, 9).applied(to: nil) == RGB(red: 0, green: 9, blue: 0))
        #expect(Report.part(.green, 9).applied(to: red) == RGB(red: 0xe5, green: 9, blue: 0x4d))
        #expect(Report.reset.applied(to: red) == nil)
    }

    @Test func aProgramColoursItsTabWithOSC6() {
        let terminal = Terminal(columns: 20, rows: 4)
        var colors: [RGB?] = []
        terminal.onTabColor = { colors.append($0) }
        terminal.write("\u{1b}]6;1;bg;red;brightness;229\u{07}\u{1b}]6;1;bg;green;brightness;72\u{1b}\\")
        terminal.write("\u{1b}]6;1;bg;blue;brightness;77\u{07}")
        #expect(terminal.tabColor == red)
        #expect(colors.count == 3)
        // The same part again changes nothing; another OSC the library does
        // not know is not a tab colour.
        terminal.write("\u{1b}]6;1;bg;blue;brightness;77\u{07}\u{1b}]7400;x=y\u{07}\u{1b}]6;1;fg;red;brightness;1\u{07}")
        #expect(colors.count == 3)
        terminal.write("\u{1b}]6;1;bg;*;default\u{07}")
        #expect(terminal.tabColor == nil)
        #expect(colors.last == .some(nil))
        // The text around the reports is still text.
        terminal.write("hola")
        #expect(terminal.screen().lines.first == "hola")
    }

    @Test func theHostOfAnSSHCommand() {
        let cases: [String: String?] = [
            "ssh prod-1": "prod-1",
            "ssh deploy@prod-1 uptime": "prod-1",
            "ssh -p 2222 -i ~/.ssh/key prod-2": "prod-2",
            "ssh -p2222 -tt prod-3": "prod-3",
            "ssh -tp 2222 prod-4": "prod-4",
            "ssh -o 'ProxyJump bastion' prod-5": "prod-5",
            "ssh -- prod-6": "prod-6",
            "ssh ssh://me@prod-7:2222": "prod-7",
            "ssh ssh://[::1]:22": "::1",
            "TERM=xterm-256color /usr/bin/ssh a@b@prod-8": "prod-8",
            "ssh": nil,
            "ssh -p 22": nil,
            "sshfs prod:/ /mnt": nil,
            "echo ssh prod": nil,
            "": nil,
        ]
        for (command, host) in cases { #expect(SSHHosts.destination(ofCommand: command) == host, "\(command)") }
    }

    @Test func aCommandLineSplitsAsTheShellSplitsIt() {
        #expect(SSHHosts.shellWords(#"a 'b c' "d \" e" f\ g"#) == ["a", "b c", "d \" e", "f g"])
        #expect(SSHHosts.shellWords("  ") == [])
        #expect(SSHHosts.shellWords("''") == [""])
    }

    @Test func theRunningCommandIsKnownUntilItEnds() {
        var watch = CommandWatch()
        #expect(watch.command == nil)
        watch.started("ssh prod-1", at: 0)
        #expect(watch.command == "ssh prod-1")
        _ = watch.ended(exitCode: 0, at: 1)
        #expect(watch.command == nil)
    }
}
