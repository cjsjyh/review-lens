import SwiftUI
import ReviewCore

struct ReviewView: View {
    @EnvironmentObject var store: ReviewStore
    @State private var columns: NavigationSplitViewVisibility = .all

    var body: some View {
        VStack(spacing: 0) {
            ReviewHeader(columns: $columns)
            Divider()
            NavigationSplitView(columnVisibility: $columns) {
                Sidebar()
                    .navigationSplitViewColumnWidth(min: 220, ideal: 280, max: 420)
                    .toolbar(removing: .sidebarToggle)
            } detail: {
                VStack(spacing: 0) {
                    AnalysisBanner()
                    switch store.selection {
                    case .file(let id):
                        if let f = store.file(id) { FileDiffView(file: f).id(f.id) }
                    default:
                        if store.viewMode == .review { IssueReviewPanel() } else { SummaryView() }
                    }
                }
            }
            .inspector(isPresented: $store.showChat) {
                ChatView()
                    .inspectorColumnWidth(min: 300, ideal: 380, max: 600)
            }
        }
    }
}

/// Row under the tab bar: title, view mode, and actions (replaces the window toolbar).
struct ReviewHeader: View {
    @EnvironmentObject var store: ReviewStore
    @Binding var columns: NavigationSplitViewVisibility

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 10) {
                iconButton(columns == .detailOnly ? "파일 목록 펼치기" : "파일 목록 접기", "sidebar.left") {
                    withAnimation { columns = columns == .detailOnly ? .all : .detailOnly }
                }
                .keyboardShortcut("s", modifiers: [.command, .control])
                if let input = store.input {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(input.title).font(.headline).lineLimit(1).truncationMode(.tail)
                        Text("\(input.baseRef) ← \(input.headRef) · 파일 \(input.files.count)개")
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    .help(input.title)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Picker("보기", selection: $store.viewMode) {
                ForEach(ViewMode.allCases) { m in Text(m.rawValue).tag(m) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 200)
            .help("설명: 변경 설명만 · 리뷰: 문제사항과 PR 코멘트 · 통합: 모두")

            HStack(spacing: 4) {
                iconButton("이 탭을 처음 화면으로 (⇧⌘N). 진행 중인 분석은 취소됩니다.", "house") { store.reset() }
                iconButton("Claude로 다시 분석", "arrow.clockwise") { store.analyze() }
                    .disabled(store.isAnalyzing)
                SettingsLink { Image(systemName: "text.badge.star").frame(width: 28, height: 24) }
                    .buttonStyle(.borderless)
                    .help("리뷰 프롬프트 편집 (⌘,)")
                iconButton(store.showChat ? "Claude 질문 창 접기 (⌘J)" : "Claude 질문 창 펼치기 (⌘J)", "sidebar.right") {
                    withAnimation { store.showChat.toggle() }
                }
                .keyboardShortcut("j", modifiers: [.command])
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .frame(height: 46)
        .background(.background)
    }

    private func iconButton(_ help: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).frame(width: 28, height: 24) }
            .buttonStyle(.borderless)
            .help(help)
    }
}

struct StatusBadge: View {
    let status: FileStatus
    var body: some View {
        let (letter, color): (String, Color) = {
            switch status {
            case .added: return ("A", .green)
            case .deleted: return ("D", .red)
            case .modified: return ("M", .blue)
            case .renamed: return ("R", .purple)
            }
        }()
        Text(letter)
            .font(.caption2.bold().monospaced())
            .foregroundStyle(color)
            .frame(width: 16, height: 16)
            .background(RoundedRectangle(cornerRadius: 3).fill(color.opacity(0.15)))
    }
}

// MARK: - Analysis progress

struct AnalysisBanner: View {
    @EnvironmentObject var store: ReviewStore

    var body: some View {
        if store.isAnalyzing {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text("Claude가 변경사항을 분석하는 중…")
                        if let start = store.analysisStartedAt {
                            Text(start, style: .timer).monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                    .font(.callout.weight(.medium))
                    Text(store.analysisActivity.last.map { "· \($0)" } ?? "diff 읽는 중")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                Button("취소") { store.cancelAnalysis() }
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(.blue.opacity(0.08))
            Divider()
        } else if store.result == nil && store.analysisError == nil {
            HStack {
                Image(systemName: "sparkles").foregroundStyle(.purple)
                Text("이 리뷰에는 분석 결과가 없습니다.").font(.callout)
                Spacer()
                Button("분석 시작") { store.analyze() }
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(.purple.opacity(0.08))
            Divider()
        } else if let err = store.analysisError {
            HStack {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(err).font(.callout).lineLimit(3).textSelection(.enabled)
                Spacer()
                Button("다시 시도") { store.analyze() }
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(.orange.opacity(0.1))
            Divider()
        }
    }
}

// MARK: - Summary

struct SummaryView: View {
    @EnvironmentObject var store: ReviewStore
    @State private var showDescription = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let input = store.input { header(input) }

                if let result = store.result {
                    section("PR 변경사항 설명", icon: "text.alignleft") {
                        HStack {
                            Text("전체 위험도").foregroundStyle(.secondary)
                            SeverityTag(severity: result.summary.riskLevel)
                        }
                        Text(result.summary.overview).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    section("핵심 변경", icon: "list.bullet") {
                        ForEach(Array(result.summary.keyChanges.enumerated()), id: \.offset) { _, item in
                            bullet(item)
                        }
                    }
                    if let focus = result.summary.reviewFocus, !focus.isEmpty {
                        section("리뷰 포인트", icon: "scope") {
                            ForEach(Array(focus.enumerated()), id: \.offset) { _, item in bullet(item) }
                        }
                    }
                    if store.viewMode.showsIssues {
                        Divider()
                        IssueReviewPanel(embedded: true)
                    }
                } else if store.isAnalyzing {
                    Text("분석이 끝나면 PR 설명, 코드 동작 설명, 잠재적인 문제가 여기에 표시됩니다.\n왼쪽에서 파일을 선택하면 diff를 먼저 볼 수 있습니다.")
                        .foregroundStyle(.secondary)
                }
            }
            .padding(24)
            .frame(maxWidth: 900, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func header(_ input: ReviewInput) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(input.title).font(.title2.bold()).textSelection(.enabled)
            HStack(spacing: 6) {
                Text(input.baseRef).font(.caption.monospaced()).padding(3).background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
                Image(systemName: "arrow.left").font(.caption)
                Text(input.headRef).font(.caption.monospaced()).padding(3).background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
                Text("· 파일 \(input.files.count)개 · +\(input.files.reduce(0) { $0 + $1.additions }) -\(input.files.reduce(0) { $0 + $1.deletions })")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !input.description.isEmpty {
                DisclosureGroup("작성자 설명", isExpanded: $showDescription) {
                    Text(input.description).font(.callout).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
                }
                .font(.callout)
            }
        }
    }

    private func section<C: View>(_ title: String, icon: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: icon).font(.headline)
            content()
        }
    }

    private func bullet(_ s: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("•").foregroundStyle(.secondary)
            Text(s).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func locationText(_ item: AnchoredIssue) -> String {
        let line = item.issue.line.map { ":\($0)" } ?? ""
        if case .external = item.anchor { return "\(item.issue.file)\(line)  (변경 범위 밖)" }
        return "\(item.issue.file)\(line)"
    }
}

struct SeverityTag: View {
    let severity: Severity
    var body: some View {
        Text(severity.label)
            .font(.caption.bold())
            .foregroundStyle(.white)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Capsule().fill(severity.color))
    }
}

extension Severity {
    var color: Color {
        switch self { case .high: return .red; case .medium: return .orange; case .low: return .yellow }
    }
}

struct IssueCard: View {
    @EnvironmentObject var store: ReviewStore
    let issue: ReviewIssue
    var location: String? = nil
    var onOpen: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                SeverityTag(severity: issue.severity)
                if let c = issue.category, !c.isEmpty {
                    Text(c).font(.caption).foregroundStyle(.secondary)
                }
                Text(issue.title).font(.callout.bold()).textSelection(.enabled)
                Spacer()
                Button {
                    store.draftQuestion(about: "[\(issue.file)\(issue.line.map { ":\($0)" } ?? "")] \"\(issue.title)\" 문제에 대해: ")
                } label: { Image(systemName: "bubble.left") }
                .buttonStyle(.borderless).help("이 문제에 대해 Claude에게 질문")
            }
            if let location {
                Button(action: { onOpen?() }) {
                    Text(location).font(.caption.monospaced()).underline(onOpen != nil)
                }
                .buttonStyle(.plain).foregroundStyle(.blue)
            }
            Text(issue.description).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            if let impact = issue.impact, !impact.isEmpty {
                labeled("영향", impact)
            }
            if let s = issue.suggestion, !s.isEmpty {
                labeled("제안", s)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(issue.severity.color.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 2).fill(issue.severity.color).frame(width: 3)
        }
    }

    private func labeled(_ label: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(label).font(.caption.bold()).foregroundStyle(.secondary).frame(width: 28, alignment: .leading)
            Text(text).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }
}
