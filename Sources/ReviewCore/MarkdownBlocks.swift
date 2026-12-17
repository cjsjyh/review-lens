import Foundation

/// Splits Claude's Markdown answers into blocks that SwiftUI can draw.
/// `AttributedString(markdown:)` only handles inline syntax well (and treats a single `~` as
/// strikethrough), so block structure (tables, headings, code fences, rules) is parsed here and
/// each block's text is passed through `Markdown.inline` before inline rendering.
public enum MarkdownBlock: Equatable, Sendable {
    case paragraph(String)
    case heading(level: Int, text: String)
    case code(language: String, text: String)
    case table(header: [String], alignments: [TableAlignment], rows: [[String]])
    case rule
}

public enum TableAlignment: Equatable, Sendable { case leading, center, trailing }

public enum Markdown {
    public static func blocks(_ text: String) -> [MarkdownBlock] {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []
        var i = 0

        func flush() {
            // Keep blank-line spacing inside the paragraph trimmed at both ends.
            while paragraph.first?.trimmingCharacters(in: .whitespaces).isEmpty == true { paragraph.removeFirst() }
            while paragraph.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { paragraph.removeLast() }
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))) }
            paragraph = []
        }

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // Fenced code block (``` or ~~~). An unclosed fence (still streaming) runs to the end.
            if let fence = ["```", "~~~"].first(where: { trimmed.hasPrefix($0) }) {
                flush()
                let lang = String(trimmed.dropFirst(fence.count)).trimmingCharacters(in: .whitespaces)
                var body: [String] = []
                i += 1
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(fence) {
                    body.append(lines[i]); i += 1
                }
                i += 1
                blocks.append(.code(language: lang, text: body.joined(separator: "\n")))
                continue
            }

            // Table: a row with pipes followed by a separator row.
            if trimmed.contains("|"), i + 1 < lines.count, let aligns = separatorAlignments(lines[i + 1]) {
                let header = cells(line)
                if header.count == aligns.count || (header.count > 0 && aligns.count > 0) {
                    flush()
                    var rows: [[String]] = []
                    i += 2
                    while i < lines.count {
                        let t = lines[i].trimmingCharacters(in: .whitespaces)
                        guard !t.isEmpty, t.contains("|") else { break }
                        rows.append(cells(lines[i])); i += 1
                    }
                    let width = max(header.count, aligns.count)
                    func pad(_ r: [String]) -> [String] {
                        r.count >= width ? Array(r.prefix(width)) : r + Array(repeating: "", count: width - r.count)
                    }
                    let alignments = (0..<width).map { $0 < aligns.count ? aligns[$0] : .leading }
                    blocks.append(.table(header: pad(header), alignments: alignments, rows: rows.map(pad)))
                    continue
                }
            }

            // ATX heading.
            if trimmed.hasPrefix("#") {
                let level = trimmed.prefix(while: { $0 == "#" }).count
                let rest = trimmed.dropFirst(level)
                if level <= 6, rest.isEmpty || rest.first == " " {
                    flush()
                    var text = rest.trimmingCharacters(in: .whitespaces)
                    while text.hasSuffix("#") { text.removeLast() }
                    blocks.append(.heading(level: level, text: text.trimmingCharacters(in: .whitespaces)))
                    i += 1; continue
                }
            }

            // Horizontal rule.
            let compact = trimmed.replacingOccurrences(of: " ", with: "")
            if compact.count >= 3, let c = compact.first, "-*_".contains(c), compact.allSatisfy({ $0 == c }) {
                flush(); blocks.append(.rule); i += 1; continue
            }

            // Blank line ends a paragraph.
            if trimmed.isEmpty { flush(); i += 1; continue }

            paragraph.append(line)
            i += 1
        }
        flush()
        return blocks
    }

    /// Prepares inline text for `AttributedString(markdown:)`:
    /// - a lone `~` (ranges like `o157~159`) is escaped so it isn't read as strikethrough;
    ///   only `~~text~~` strikes through.
    /// - `- ` / `* ` / `+ ` bullets become `•` since inline parsing doesn't draw lists.
    /// Code spans are left untouched.
    public static func inline(_ text: String) -> String {
        let lines = text.components(separatedBy: "\n").map { line -> String in
            var l = line
            let indent = l.prefix(while: { $0 == " " || $0 == "\t" })
            let rest = l.dropFirst(indent.count)
            if rest.count >= 2, "-*+".contains(rest.first!), rest.dropFirst().first == " " {
                l = indent + "• " + rest.dropFirst(2)
            }
            return l
        }
        let joined = lines.joined(separator: "\n")

        var out = ""
        let chars = Array(joined)
        var k = 0
        var codeTicks = 0      // length of the backtick run that opened the current code span
        while k < chars.count {
            let c = chars[k]
            if c == "`" {
                var n = 0
                while k + n < chars.count, chars[k + n] == "`" { n += 1 }
                if codeTicks == 0 { codeTicks = n } else if n == codeTicks { codeTicks = 0 }
                out.append(String(repeating: "`", count: n)); k += n; continue
            }
            if c == "\\", k + 1 < chars.count {
                out.append(c); out.append(chars[k + 1]); k += 2; continue
            }
            if c == "~", codeTicks == 0 {
                var n = 0
                while k + n < chars.count, chars[k + n] == "~" { n += 1 }
                if n == 2 { out.append("~~") } else { out.append(String(repeating: "\\~", count: n)) }
                k += n; continue
            }
            out.append(c); k += 1
        }
        return out
    }

    /// Splits a table row on `|` that are not escaped or inside a code span.
    static func cells(_ line: String) -> [String] {
        var t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("|") { t.removeFirst() }
        if t.hasSuffix("|") && !t.hasSuffix("\\|") { t.removeLast() }
        var cells: [String] = []
        var cur = ""
        var inCode = false
        var prev: Character? = nil
        for ch in t {
            if ch == "`" { inCode.toggle() }
            if ch == "|", !inCode, prev != "\\" {
                cells.append(cur.trimmingCharacters(in: .whitespaces)); cur = ""
            } else if ch == "|", prev == "\\" {
                cur.removeLast(); cur.append("|")
            } else {
                cur.append(ch)
            }
            prev = ch
        }
        cells.append(cur.trimmingCharacters(in: .whitespaces))
        return cells
    }

    /// Returns column alignments if `line` is a table separator row like `|---|:--:|`.
    static func separatorAlignments(_ line: String) -> [TableAlignment]? {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard t.contains("-"), t.allSatisfy({ "|:- \t".contains($0) }) else { return nil }
        let parts = cells(t)
        guard !parts.isEmpty else { return nil }
        var result: [TableAlignment] = []
        for p in parts {
            guard p.contains("-") else { return nil }
            let l = p.hasPrefix(":"), r = p.hasSuffix(":")
            result.append(l && r ? .center : r ? .trailing : .leading)
        }
        // A lone "---" line is a rule, not a table separator.
        if parts.count == 1 && !t.contains("|") { return nil }
        return result
    }
}
