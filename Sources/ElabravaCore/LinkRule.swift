import Foundation

/// `[links] rules`: text that names something on the web without its URL,
/// such as an issue `infrastructure #49` or a ticket `OPS-12`, becomes a link
/// to the URL its rule builds (`docs/specs/links.md`). A rule is a regular
/// expression and a URL template, with `$0` for the whole match and `$1` to
/// `$9` for its groups.
public struct LinkRule: Sendable, Equatable {
    public let pattern: String
    public let template: String
    let expression: NSRegularExpression

    public static func == (first: LinkRule, second: LinkRule) -> Bool {
        first.pattern == second.pattern && first.template == second.template
    }

    public struct Problem: Error, Equatable, Sendable {
        public var message: String
    }

    /// A rule's line: the pattern, white space, then the template, which is
    /// the last word (a URL holds no space; the pattern may). The template
    /// starts with `https://` or `http://`, the only links a rule may make;
    /// a pattern that matches empty text is refused.
    public static func parse(_ line: String) -> Result<LinkRule, Problem> {
        let line = line.trimmingCharacters(in: .whitespaces)
        guard let space = line.lastIndex(where: \.isWhitespace) else {
            return .failure(Problem(message: "\"\(line)\" needs a pattern, a space and a URL"))
        }
        let pattern = String(line[..<space]).trimmingCharacters(in: .whitespaces)
        let template = String(line[line.index(after: space)...])
        let lowered = template.lowercased()
        guard lowered.hasPrefix("https://") || lowered.hasPrefix("http://") else {
            return .failure(Problem(message: "\"\(template)\" is not an http or https URL"))
        }
        guard !pattern.isEmpty, let expression = try? NSRegularExpression(pattern: pattern) else {
            return .failure(Problem(message: "\"\(pattern)\" is not a regular expression"))
        }
        guard expression.firstMatch(in: "", range: NSRange(location: 0, length: 0)) == nil else {
            return .failure(Problem(message: "\"\(pattern)\" matches empty text"))
        }
        return .success(LinkRule(pattern: pattern, template: template, expression: expression))
    }

    /// Every rule of the list, or the first problem with its rule's place.
    public static func rules(_ lines: [String]) -> Result<[LinkRule], Problem> {
        var rules: [LinkRule] = []
        for (index, line) in lines.enumerated() {
            switch parse(line) {
            case .success(let rule): rules.append(rule)
            case .failure(let problem): return .failure(Problem(message: "rule \(index + 1): \(problem.message)"))
            }
        }
        return .success(rules)
    }

    /// The characters a filled-in group keeps as they are: a path's, so
    /// `owner/repo` stays a path and a space, `?` or `#` cannot change what
    /// the URL names.
    private static let kept = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~/"))

    /// The template with `$0` to `$9` filled in from `match` in `string`,
    /// each encoded; a group that took no part is empty, and `$$` is `$`.
    func url(for match: NSTextCheckingResult, in string: NSString) -> String {
        var url = ""
        var characters = template.makeIterator()
        while let character = characters.next() {
            guard character == "$" else {
                url.append(character)
                continue
            }
            guard let next = characters.next() else {
                url.append("$")
                break
            }
            if next == "$" {
                url.append("$")
            } else if let group = next.wholeNumberValue {
                guard group < match.numberOfRanges, match.range(at: group).location != NSNotFound else { continue }
                let text = string.substring(with: match.range(at: group))
                url += text.addingPercentEncoding(withAllowedCharacters: Self.kept) ?? ""
            } else {
                url.append("$")
                url.append(next)
            }
        }
        return url
    }
}
