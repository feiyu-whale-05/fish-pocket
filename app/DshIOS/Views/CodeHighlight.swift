import Foundation

/// Enough syntax colouring for the code blocks replies carry: comments, strings, numbers and the
/// keywords of the languages those blocks are usually written in. A small scanner rather than a
/// highlighting library — the app draws code in one monospaced face and the palette's greys.
enum CodeHighlight {
    enum Kind: Equatable {
        case plain
        case keyword
        /// A JSON or YAML key: the string or word before the colon.
        case key
        case string
        case comment
        case number
    }

    struct Segment: Equatable {
        let text: String
        let kind: Kind
    }

    /// Languages with rules of their own; anything else is drawn as it is.
    private enum Family: Equatable {
        case swift
        case javascript
        case python
        case shell
        case yaml
        case json
    }

    /// Above this a block is drawn plain: tokenising a whole file on every scroll is not worth a
    /// colour.
    private static let limit = 20_000

    static func segments(in code: String, language: String?) -> [Segment] {
        guard let family = family(of: language), code.utf16.count <= limit else {
            return code.isEmpty ? [] : [Segment(text: code, kind: .plain)]
        }
        return Scanner(code: code, family: family).run()
    }

    private static func family(of language: String?) -> Family? {
        switch language?.trimmingCharacters(in: .whitespaces).lowercased() ?? "" {
        case "swift": .swift
        case "js", "javascript", "ts", "typescript", "jsx", "tsx", "mjs", "cjs": .javascript
        case "py", "python": .python
        case "sh", "bash", "shell", "zsh", "console": .shell
        case "yaml", "yml": .yaml
        case "json", "jsonc": .json
        default: nil
        }
    }

    private struct Rule {
        let regex: NSRegularExpression
        let kind: Kind
        /// Lower wins when two rules match at the same place.
        let priority: Int
    }

    private struct Scanner {
        private let code: String
        private let ns: NSString
        private let family: Family
        private let rules: [Rule]
        private let keywords: Set<String>

        init(code: String, family: Family) {
            self.code = code
            self.ns = code as NSString
            self.family = family
            self.rules = Self.rules(for: family)
            self.keywords = Self.keywords(for: family)
        }

        func run() -> [Segment] {
            let length = ns.length
            guard length > 0 else { return [] }
            let whole = NSRange(location: 0, length: length)
            var found: [(start: Int, end: Int, kind: Kind, priority: Int)] = []
            for rule in rules {
                for match in rule.regex.matches(in: code, range: whole) where match.range.length > 0 {
                    found.append((match.range.location, match.range.location + match.range.length, rule.kind, rule.priority))
                }
            }
            found.sort { $0.start == $1.start ? $0.priority < $1.priority : $0.start < $1.start }

            var segments: [Segment] = []
            var cursor = 0
            for item in found {
                // A comment or a string taken whole keeps the words inside it out.
                guard item.start >= cursor else { continue }
                if item.start > cursor { append(plain: substring(cursor, item.start), to: &segments) }
                var kind = item.kind
                let text = substring(item.start, item.end)
                if kind == .keyword { kind = keywords.contains(text) ? .keyword : .plain }
                if kind == .string, family == .json || family == .yaml, colonFollows(item.end) { kind = .key }
                if kind == .keyword, family == .json || family == .yaml, colonFollows(item.end) { kind = .key }
                segments.append(Segment(text: text, kind: kind))
                cursor = item.end
            }
            if cursor < length { append(plain: substring(cursor, length), to: &segments) }
            return merged(segments)
        }

        private func substring(_ start: Int, _ end: Int) -> String {
            ns.substring(with: NSRange(location: start, length: end - start))
        }

        /// Spaces and tabs, then a colon: a key rather than a value.
        private func colonFollows(_ index: Int) -> Bool {
            var i = index
            while i < ns.length {
                let character = ns.character(at: i)
                if character == 0x20 || character == 0x09 { i += 1; continue }
                return character == 0x3A
            }
            return false
        }

        private func append(plain text: String, to segments: inout [Segment]) {
            guard !text.isEmpty else { return }
            if let last = segments.last, last.kind == .plain {
                segments[segments.count - 1] = Segment(text: last.text + text, kind: .plain)
            } else {
                segments.append(Segment(text: text, kind: .plain))
            }
        }

        private func merged(_ segments: [Segment]) -> [Segment] {
            var out: [Segment] = []
            for segment in segments {
                if let last = out.last, last.kind == segment.kind {
                    out[out.count - 1] = Segment(text: last.text + segment.text, kind: segment.kind)
                } else {
                    out.append(segment)
                }
            }
            return out
        }

        private static func rules(for family: Family) -> [Rule] {
            var patterns: [(String, Kind, Int)] = []
            switch family {
            case .swift, .javascript: patterns.append(("//[^\\n]*", .comment, 0))
            case .python, .shell, .yaml: patterns.append(("#[^\\n]*", .comment, 0))
            case .json: break
            }
            patterns.append(("\"(?:\\\\.|[^\"\\\\\\n])*\"", .string, 1))
            if family != .json { patterns.append(("'(?:\\\\.|[^'\\\\\\n])*'", .string, 1)) }
            patterns.append(("\\b\\d+(?:\\.\\d+)?\\b", .number, 2))
            patterns.append(("[A-Za-z_][A-Za-z0-9_]*", .keyword, 3))
            return patterns.compactMap { item -> Rule? in
                guard let regex = try? NSRegularExpression(pattern: item.0) else { return nil }
                return Rule(regex: regex, kind: item.1, priority: item.2)
            }
        }

        private static func keywords(for family: Family) -> Set<String> {
            switch family {
            case .swift:
                return ["let", "var", "if", "else", "for", "while", "repeat", "return", "class", "struct", "enum", "protocol",
                        "extension", "import", "guard", "switch", "case", "default", "init", "deinit", "self", "super", "throws",
                        "throw", "try", "catch", "do", "defer", "in", "where", "async", "await", "actor", "static", "private",
                        "public", "internal", "fileprivate", "open", "final", "override", "mutating", "nonmutating", "lazy",
                        "weak", "unowned", "some", "any", "nil", "true", "false"]
            case .javascript:
                return ["const", "let", "var", "function", "return", "if", "else", "for", "while", "class", "extends", "new",
                        "import", "export", "default", "async", "await", "try", "catch", "throw", "typeof", "instanceof", "of",
                        "in", "this", "super", "null", "undefined", "true", "false", "switch", "case", "break", "continue", "yield"]
            case .python:
                return ["def", "class", "return", "if", "elif", "else", "for", "while", "import", "from", "as", "try", "except",
                        "finally", "with", "lambda", "pass", "break", "continue", "raise", "and", "or", "not", "in", "is",
                        "None", "True", "False", "async", "await", "yield", "global", "nonlocal"]
            case .shell:
                return ["if", "then", "else", "elif", "fi", "for", "do", "done", "while", "case", "esac", "function", "return",
                        "local", "export", "source", "echo", "cd", "exit", "set", "unset", "read", "test", "in"]
            case .yaml:
                return ["true", "false", "null", "yes", "no", "on", "off"]
            case .json:
                return ["true", "false", "null"]
            }
        }
    }
}
