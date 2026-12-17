import SwiftUI
import ReviewCore

/// One file's diff with Claude's per-hunk explanations and inline issue markers.
struct FileDiffView: View {
    @EnvironmentObject var store: ReviewStore
    let file: DiffFile

    private enum Row: Identifiable {
        case fileIssue(ReviewIssue)
        case hunkHeader(Hunk)
        case note(Hunk)
        case line(Hunk, DiffLine, hasIssue: Severity?)
        case issue(ReviewIssue)

        var id: String {
            switch self {
            case .fileIssue(let i): return "issue-\(i.id)"
            case .hunkHeader(let h): return h.id
            case .note(let h): return "note-\(h.id)"
            case .line(let h, let l, _): return "\(h.id)-\(l.id)"
            case .issue(let i): return "issue-\(i.id)"
            }
        }
    }

    private var rows: [Row] {
        let showNotes = store.viewMode.showsExplanations
        let showIssues = store.viewMode.showsIssues
        var rows: [Row] = showIssues ? (store.issuesByFile[file.id] ?? []).map { .fileIssue($0) } : []
        for h in file.hunks {
            rows.append(.hunkHeader(h))
            if showNotes { rows.append(.note(h)) }
            if showIssues { for i in store.issuesByHunk[h.id] ?? [] { rows.append(.issue(i)) } }
            let lineIssues = showIssues ? (store.issuesByLine[h.id] ?? [:]) : [:]
            for l in h.lines {
                let issues = lineIssues[l.id] ?? []
                rows.append(.line(h, l, hasIssue: issues.map(\.severity).min()))
                for i in issues { rows.append(.issue(i)) }
            }
        }
        return rows
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if file.isBinary {
                placeholder("바이너리 파일입니다.")
            } else if file.hunks.isEmpty {
                placeholder(file.status == .renamed ? "이름만 변경되었습니다." : "표시할 변경 내용이 없습니다.")
            } else {
                ScrollViewReader { proxy in
                    ScrollView([.vertical]) {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(rows) { row in
                                rowView(row).id(row.id)
                            }
                        }
                        .padding(.bottom, 40)
                    }
                    .onChange(of: store.scrollTarget) { _, target in
                        guard let target else { return }
                        withAnimation { proxy.scrollTo(target, anchor: .center) }
                        store.scrollTarget = nil
                    }
                    .onAppear {
                        if let t = store.scrollTarget {
                            DispatchQueue.main.async { proxy.scrollTo(t, anchor: .center); store.scrollTarget = nil }
                        }
                    }
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            StatusBadge(status: file.status)
            Text(file.path).font(.headline.monospaced()).textSelection(.enabled).lineLimit(1).truncationMode(.head)
            if file.status == .renamed, let old = file.oldPath {
                Text("← \(old)").font(.caption.monospaced()).foregroundStyle(.secondary)
            }
            Spacer()
            Text("+\(file.additions)").foregroundStyle(.green).font(.callout.monospacedDigit())
            Text("-\(file.deletions)").foregroundStyle(.red).font(.callout.monospacedDigit())
            if store.isReviewed(file) {
                Button { store.setReviewed(file, false) } label: {
                    Label("확인 완료", systemImage: "checkmark.circle.fill")
                }
                .foregroundStyle(.green)
                .help("확인 완료 해제")
            } else {
                Button { store.markReviewedAndNext(file) } label: {
                    Label("확인 완료 → 다음", systemImage: "checkmark.circle")
                }
                .keyboardShortcut(.return, modifiers: [.command, .shift])
                .help("확인 완료로 표시하고 다음 파일로 (⇧⌘↩)")
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
    }

    private func placeholder(_ s: String) -> some View {
        Text(s).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func rowView(_ row: Row) -> some View {
        switch row {
        case .fileIssue(let i), .issue(let i):
            IssueCard(issue: i)
                .padding(.horizontal, 14).padding(.vertical, 6)
        case .hunkHeader(let h):
            HStack {
                Text(h.header).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 14).padding(.vertical, 4)
            .background(Color.blue.opacity(0.06))
            .padding(.top, 10)
        case .note(let h):
            HunkNoteView(hunk: h, file: file, note: store.notesByHunk[h.id], analyzing: store.isAnalyzing)
        case .line(_, let l, let sev):
            LineRow(line: l, issueSeverity: sev)
        }
    }
}

struct HunkNoteView: View {
    @EnvironmentObject var store: ReviewStore
    let hunk: Hunk
    let file: DiffFile
    let note: HunkNote?
    let analyzing: Bool

    var body: some View {
        if let note {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles").foregroundStyle(.purple)
                    Text(note.title).font(.callout.bold()).textSelection(.enabled)
                    Spacer()
                    Button {
                        let range = hunk.newRange.map { ":\($0.lowerBound)-\($0.upperBound)" } ?? ""
                        store.draftQuestion(about: "[\(file.path)\(range)] 이 변경에 대해: ")
                    } label: { Image(systemName: "bubble.left") }
                    .buttonStyle(.borderless).help("이 코드에 대해 Claude에게 질문")
                }
                Text(note.explanation).font(.callout).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.purple.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
            .padding(.horizontal, 14).padding(.vertical, 6)
        } else if analyzing {
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text("코드 설명 생성 중…").font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14).padding(.vertical, 4)
        }
    }
}

struct LineRow: View {
    let line: DiffLine
    let issueSeverity: Severity?

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            Rectangle()
                .fill(issueSeverity?.color ?? .clear)
                .frame(width: 3)
            Text(line.oldLine.map(String.init) ?? "")
                .frame(width: 44, alignment: .trailing)
                .foregroundStyle(.tertiary)
            Text(line.newLine.map(String.init) ?? "")
                .frame(width: 44, alignment: .trailing)
                .foregroundStyle(.tertiary)
            Text(marker)
                .frame(width: 18)
                .foregroundStyle(markerColor)
            Text(line.text.isEmpty ? " " : line.text)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 12, design: .monospaced))
        .padding(.vertical, 1)
        .background(background)
    }

    private var marker: String {
        switch line.kind { case .added: return "+"; case .deleted: return "-"; default: return "" }
    }
    private var markerColor: Color {
        switch line.kind { case .added: return .green; case .deleted: return .red; default: return .secondary }
    }
    private var background: Color {
        switch line.kind {
        case .added: return .green.opacity(0.12)
        case .deleted: return .red.opacity(0.12)
        case .meta: return .gray.opacity(0.08)
        case .context: return .clear
        }
    }
}
