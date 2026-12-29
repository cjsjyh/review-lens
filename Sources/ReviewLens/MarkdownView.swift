import SwiftUI
import AppKit
import ReviewCore

/// Renders Claude's Markdown answer: paragraphs, headings, code blocks, rules and tables.
struct MarkdownView: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(Markdown.blocks(text).enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
        .textSelection(.enabled)
    }

    @ViewBuilder
    private func blockView(_ block: MarkdownBlock) -> some View {
        switch block {
        case .paragraph(let s):
            Text(Self.inline(s))
                .font(.callout)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
        case .heading(let level, let s):
            Text(Self.inline(s))
                .font(level <= 1 ? .title3.bold() : level == 2 ? .headline : .callout.bold())
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
        case .code(let lang, let s):
            CodeBlockView(language: lang, code: s)
        case .rule:
            Divider()
        case .table(let header, let alignments, let rows):
            MarkdownTable(header: header, alignments: alignments, rows: rows)
        }
    }

    static func inline(_ s: String) -> AttributedString {
        var a = (try? AttributedString(markdown: Markdown.inline(s),
                                       options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(s)
        styleInlineCode(&a)
        return a
    }

    /// `code` spans: monospaced, tinted, on a subtle chip background, with a thin space of padding.
    private static func styleInlineCode(_ a: inout AttributedString) {
        let ranges = a.runs.filter { $0.inlinePresentationIntent?.contains(.code) == true }.map(\.range)
        for r in ranges.reversed() {
            var piece = AttributedString("\u{2009}") + AttributedString(a[r].characters) + AttributedString("\u{2009}")
            piece.font = .system(size: 11.5, weight: .medium, design: .monospaced)
            piece.foregroundColor = InlineCodeStyle.foreground
            piece.backgroundColor = InlineCodeStyle.background
            a.replaceSubrange(r, with: piece)
        }
    }
}

enum InlineCodeStyle {
    private static func dynamic(_ light: NSColor, _ dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light })
    }
    static let foreground = dynamic(NSColor(srgbRed: 0.70, green: 0.16, blue: 0.36, alpha: 1),
                                    NSColor(srgbRed: 1.00, green: 0.55, blue: 0.70, alpha: 1))
    static let background = dynamic(NSColor(white: 0, alpha: 0.07), NSColor(white: 1, alpha: 0.10))
}

/// Fenced code block: header with the language and a copy button, syntax colors, horizontal scroll.
struct CodeBlockView: View {
    let language: String
    let code: String
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(language.isEmpty ? "code" : language)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code, forType: .string)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                } label: {
                    Label(copied ? "복사됨" : "복사", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .tooltip("코드를 클립보드에 복사")
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Color.primary.opacity(0.06))
            Divider()
            ScrollView(.horizontal) {
                Text(highlighted)
                    .font(.system(size: 12, design: .monospaced))
                    .lineSpacing(3)
                    .fixedSize()
                    .padding(.horizontal, 12).padding(.vertical, 10)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .textBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.15)))
    }

    private var highlighted: AttributedString {
        guard let lang = Self.language(for: language) else { return AttributedString(code) }
        let lines = code.components(separatedBy: "\n")
        let tokens = SyntaxHighlighter.highlight(lines: lines, language: lang)
        var out = AttributedString()
        for (n, (line, t)) in zip(lines, tokens).enumerated() {
            if n > 0 { out += AttributedString("\n") }
            out += SyntaxPalette.attributed(line, tokens: t)
        }
        return out
    }

    static func language(for fence: String) -> SyntaxLanguage? {
        let aliases = ["kotlin": "kt", "python": "py", "typescript": "ts", "javascript": "js", "bash": "sh",
                       "shell": "sh", "zsh": "sh", "console": "sh", "golang": "go", "ruby": "rb", "rust": "rs",
                       "csharp": "cs", "c#": "cs", "c++": "cpp", "objc": "m", "objective-c": "m", "yaml": "yml",
                       "dockerfile": "sh", "gradle": "gradle", "html": "html", "xml": "xml"]
        let key = fence.lowercased().split(separator: " ").first.map(String.init) ?? ""
        guard !key.isEmpty else { return nil }
        return SyntaxLanguage.forPath("x." + (aliases[key] ?? key))
    }
}

/// Table drawn as a grid of cells with 1pt lines between them, a tinted header and zebra rows.
struct MarkdownTable: View {
    let header: [String]
    let alignments: [TableAlignment]
    let rows: [[String]]

    var body: some View {
        Grid(alignment: .topLeading, horizontalSpacing: 1, verticalSpacing: 1) {
            GridRow {
                ForEach(header.indices, id: \.self) { c in
                    cell(header[c], column: c, background: Color.accentColor.opacity(0.14), bold: true)
                }
            }
            ForEach(rows.indices, id: \.self) { r in
                GridRow {
                    ForEach(rows[r].indices, id: \.self) { c in
                        cell(rows[r][c], column: c,
                             background: r % 2 == 0 ? Color.clear : Color.primary.opacity(0.035),
                             bold: c == 0 && header.first?.isEmpty == true)
                    }
                }
            }
        }
        .background(Color.primary.opacity(0.18))          // shows through the 1pt gaps as grid lines
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.18)))
        .fixedSize(horizontal: false, vertical: true)
    }

    private func cell(_ s: String, column: Int, background: Color, bold: Bool) -> some View {
        let a = column < alignments.count ? alignments[column] : .leading
        let h: HorizontalAlignment = a == .center ? .center : a == .trailing ? .trailing : .leading
        let frameAlign: Alignment = a == .center ? .top : a == .trailing ? .topTrailing : .topLeading
        return Text(MarkdownView.inline(s))
            .font(bold ? .callout.weight(.semibold) : .callout)
            .lineSpacing(2)
            .multilineTextAlignment(a == .center ? .center : a == .trailing ? .trailing : .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10).padding(.vertical, 7)
            .frame(minWidth: 48, maxWidth: .infinity, maxHeight: .infinity, alignment: frameAlign)
            // Opaque base so the line color only shows in the gaps, then the row tint on top of it.
            .background { ZStack { Color(nsColor: .textBackgroundColor); background } }
            .gridColumnAlignment(h)
    }
}
