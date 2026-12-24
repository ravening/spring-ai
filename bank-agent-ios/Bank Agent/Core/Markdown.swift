//
//  Markdown.swift
//  Bank Agent
//
//  Small, dependency-free Markdown parser for assistant answers (port of markdown.ts).
//  Supports headings, paragraphs, bold/italic/inline code/links, bullet and numbered
//  lists, blockquotes, fenced code blocks, horizontal rules and GFM tables.
//

import Foundation

enum InlineToken: Hashable {
    case text(String)
    case strong(String)
    case em(String)
    case code(String)
    case link(text: String, href: String)
}

enum MarkdownBlock: Hashable {
    case heading(level: Int, text: String)
    case paragraph(String)
    case list(ordered: Bool, items: [String])
    case code(language: String, text: String)
    case quote(String)
    case table(headers: [String], rows: [[String]])
    case rule
}

enum MarkdownParser {
    private static let inlineRegex = try! NSRegularExpression(
        pattern: "(\\*\\*([^*]+)\\*\\*)|(\\*([^*]+)\\*)|(_([^_]+)_)|(`([^`]+)`)|(\\[([^\\]]+)\\]\\(([^)]+)\\))"
    )

    static func parseInline(_ input: String) -> [InlineToken] {
        let ns = input as NSString
        let matches = inlineRegex.matches(in: input, range: NSRange(location: 0, length: ns.length))
        var tokens: [InlineToken] = []
        var lastIndex = 0

        for match in matches {
            let index = match.range.location
            if index > lastIndex {
                tokens.append(.text(ns.substring(with: NSRange(location: lastIndex, length: index - lastIndex))))
            }
            func group(_ n: Int) -> String? {
                let range = match.range(at: n)
                guard range.location != NSNotFound else { return nil }
                return ns.substring(with: range)
            }
            if let value = group(2) {
                tokens.append(.strong(value))
            } else if let value = group(4) {
                tokens.append(.em(value))
            } else if let value = group(6) {
                tokens.append(.em(value))
            } else if let value = group(8) {
                tokens.append(.code(value))
            } else if let text = group(10), let href = group(11) {
                tokens.append(.link(text: text, href: href))
            }
            lastIndex = index + match.range.length
        }
        if lastIndex < ns.length {
            tokens.append(.text(ns.substring(with: NSRange(location: lastIndex, length: ns.length - lastIndex))))
        }
        return tokens.isEmpty ? [.text(input)] : tokens
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        let cells = splitTableRow(line)
        guard !cells.isEmpty else { return false }
        let regex = try! NSRegularExpression(pattern: "^:?-{2,}:?$")
        return cells.allSatisfy { cell in
            let range = NSRange(location: 0, length: (cell as NSString).length)
            return regex.firstMatch(in: cell, range: range) != nil
        }
    }

    private static func splitTableRow(_ line: String) -> [String] {
        var trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("|") { trimmed.removeFirst() }
        if trimmed.hasSuffix("|") { trimmed.removeLast() }
        return trimmed.split(separator: "|", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func firstRegexGroups(_ pattern: String, in line: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = line as NSString
        guard let match = regex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return nil }
        var groups: [String] = []
        for i in 0..<match.numberOfRanges {
            let range = match.range(at: i)
            groups.append(range.location == NSNotFound ? "" : ns.substring(with: range))
        }
        return groups
    }

    static func parse(_ input: String) -> [MarkdownBlock] {
        guard !input.isEmpty else { return [] }
        var lines = input.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []
        var i = 0

        func flushParagraph() {
            if !paragraph.isEmpty {
                blocks.append(.paragraph(paragraph.joined(separator: " ").trimmed))
                paragraph.removeAll()
            }
        }

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // Fenced code block
            if trimmed.hasPrefix("```") {
                flushParagraph()
                let language = String(trimmed.dropFirst(3)).trimmed
                var code: [String] = []
                i += 1
                while i < lines.count && !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    code.append(lines[i])
                    i += 1
                }
                i += 1 // closing fence (or EOF)
                blocks.append(.code(language: language, text: code.joined(separator: "\n")))
                continue
            }

            // Table: header line followed by a |---|---| separator
            if trimmed.contains("|"), i + 1 < lines.count, isTableSeparator(lines[i + 1]) {
                flushParagraph()
                let headers = splitTableRow(trimmed)
                i += 2
                var rows: [[String]] = []
                while i < lines.count {
                    let rowTrimmed = lines[i].trimmingCharacters(in: .whitespaces)
                    if rowTrimmed.isEmpty || !rowTrimmed.contains("|") { break }
                    rows.append(splitTableRow(lines[i]))
                    i += 1
                }
                blocks.append(.table(headers: headers, rows: rows))
                continue
            }

            if trimmed.isEmpty {
                flushParagraph()
                i += 1
                continue
            }

            if let groups = firstRegexGroups("^(#{1,6})\\s+(.*)$", in: trimmed), groups.count >= 3 {
                flushParagraph()
                blocks.append(.heading(level: groups[1].count, text: groups[2]))
                i += 1
                continue
            }

            if firstRegexGroups("^(-{3,}|\\*{3,}|_{3,})$", in: trimmed) != nil {
                flushParagraph()
                blocks.append(.rule)
                i += 1
                continue
            }

            let bullet = firstRegexGroups("^\\s*[-*+]\\s+(.*)$", in: line)
            let ordered = firstRegexGroups("^\\s*\\d+\\.\\s+(.*)$", in: line)
            if bullet != nil || ordered != nil {
                flushParagraph()
                let isOrdered = ordered != nil
                let pattern = isOrdered ? "^\\s*\\d+\\.\\s+(.*)$" : "^\\s*[-*+]\\s+(.*)$"
                var items: [String] = []
                while i < lines.count {
                    guard let groups = firstRegexGroups(pattern, in: lines[i]), groups.count >= 2 else { break }
                    items.append(groups[1])
                    i += 1
                }
                blocks.append(.list(ordered: isOrdered, items: items))
                continue
            }

            if trimmed.hasPrefix(">") {
                flushParagraph()
                var quote: [String] = []
                while i < lines.count {
                    let qTrimmed = lines[i].trimmingCharacters(in: .whitespaces)
                    guard qTrimmed.hasPrefix(">") else { break }
                    var text = String(qTrimmed.dropFirst())
                    if text.hasPrefix(" ") { text.removeFirst() }
                    quote.append(text)
                    i += 1
                }
                blocks.append(.quote(quote.joined(separator: " ").trimmed))
                continue
            }

            paragraph.append(trimmed)
            i += 1
        }
        flushParagraph()
        return blocks
    }
}

// MARK: - Plain text helpers

enum MarkdownText {
    /// Plain-text view used for notification bodies and speech.
    static func strip(_ input: String) -> String {
        guard !input.isEmpty else { return "" }
        var text = input
        text = replace(text, "```[\\s\\S]*?```", " ")
        text = replace(text, "(?m)^\\s*[-*+]\\s+", "")
        text = replace(text, "(?m)^\\s*\\d+\\.\\s+", "")
        text = replace(text, "(?m)^\\s*#{1,6}\\s+", "")
        text = replace(text, "(?m)^\\s*\\|.*\\|\\s*$", " ")
        text = replace(text, "\\*{1,2}([^*]+)\\*{1,2}", "$1")
        text = replace(text, "_([^_]+)_", "$1")
        text = replace(text, "`([^`]+)`", "$1")
        text = replace(text, "\\[([^\\]]+)\\]\\([^)]+\\)", "$1")
        text = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return text.trimmed
    }

    private static func replace(_ text: String, _ pattern: String, _ replacement: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let range = NSRange(location: 0, length: (text as NSString).length)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: replacement)
    }
}
