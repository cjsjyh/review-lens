import SwiftUI
import ReviewCore

struct ReviewView: View {
    @EnvironmentObject var store: ReviewStore
    @State private var showSidebar = true
    @AppStorage("sidebarWidth") private var sidebarWidth = 280.0
    @AppStorage("chatWidth") private var chatWidth = 380.0

    /// Panes are laid out by hand instead of NavigationSplitView + inspector: those collapse the
    /// sidebar into an overlay in narrow windows and cap the chat width. Here both side panes are
    /// dragged freely, and in a narrow window they shrink so the middle pane keeps its minimum.
    static let sidebarMin = 180.0, sidebarMax = 520.0
    static let chatMin = 280.0
    static let detailMin = 360.0

    var body: some View {
        VStack(spacing: 0) {
            ReviewHeader(showSidebar: $showSidebar)
                .zIndex(1)   // its "copied" notice hangs over the panes below
            Divider()
            GeometryReader { geo in
                let w = paneWidths(total: geo.size.width)
                HStack(spacing: 0) {
                    if showSidebar {
                        Sidebar()
                            .frame(width: w.sidebar)
                            .transition(.move(edge: .leading))
                        PaneDivider(width: w.sidebar, grows: .right) { sidebarWidth = clampSidebar($0, total: geo.size.width) }
                    }
                    detail
                        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
                    if store.showChat {
                        PaneDivider(width: w.chat, grows: .left) { chatWidth = clampChat($0, total: geo.size.width) }
                        ChatView()
                            .frame(width: w.chat)
                            .transition(.move(edge: .trailing))
                    }
                }
            }
        }
    }

    private var detail: some View {
        VStack(spacing: 0) {
            AnalysisBanner()
            switch store.selection {
            case .file(let id):
                if let f = store.file(id) { FileDiffView(file: f).id(f.id) }
            default:
                if store.viewMode == .review { IssueReviewPanel() } else { SummaryView() }
            }
            Divider()
            PRCommentBar().padding(.horizontal, 24).padding(.vertical, 10)
        }
    }

    private var dividers: Double { (showSidebar ? 1 : 0) + (store.showChat ? 1 : 0) }

    /// Widths actually drawn: the saved widths, shrunk (chat first, then the sidebar) when the
    /// window is too narrow to give the middle pane its minimum width.
    private func paneWidths(total: Double) -> (sidebar: Double, chat: Double) {
        var side = showSidebar ? min(max(sidebarWidth, Self.sidebarMin), Self.sidebarMax) : 0
        var chat = store.showChat ? max(chatWidth, Self.chatMin) : 0
        var over = side + chat + dividers + Self.detailMin - total
        if over > 0, store.showChat {
            let cut = min(over, chat - Self.chatMin); chat -= cut; over -= cut
        }
        if over > 0, showSidebar {
            let cut = min(over, side - Self.sidebarMin); side -= cut; over -= cut
        }
        return (side, chat)
    }

    private func clampSidebar(_ v: Double, total: Double) -> Double {
        let chat = store.showChat ? paneWidths(total: total).chat : 0
        let room = total - chat - dividers - Self.detailMin
        return max(Self.sidebarMin, min(v, Self.sidebarMax, room))
    }

    private func clampChat(_ v: Double, total: Double) -> Double {
        let side = showSidebar ? paneWidths(total: total).sidebar : 0
        let room = total - side - dividers - Self.detailMin
        return max(Self.chatMin, min(v, room))
    }
}

/// 1pt divider between panes with a wider invisible grab area and the resize cursor.
struct PaneDivider: View {
    enum Direction { case left, right }
    /// Current width of the pane this divider resizes.
    let width: Double
    /// Which way the pane grows when the divider is dragged.
    let grows: Direction
    let onResize: (Double) -> Void
    @State private var startWidth: Double?

    var body: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(width: 1)
            .overlay {
                Color.clear
                    .frame(width: 9)
                    .contentShape(Rectangle())
                    .onHover { inside in
                        if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { g in
                                let start = startWidth ?? width
                                startWidth = start
                                let dx = g.translation.width
                                onResize(grows == .right ? start + dx : start - dx)
                            }
                            .onEnded { _ in startWidth = nil }
                    )
            }
            .zIndex(1)
    }
}

/// Row under the tab bar: title, view mode, and actions (replaces the window toolbar).
struct ReviewHeader: View {
    @EnvironmentObject var store: ReviewStore
    @EnvironmentObject var tabs: TabsModel
    @Binding var showSidebar: Bool
    @Environment(\.openURL) private var openURL
    /// Branch name just copied, shown in a notice for a moment.
    @State private var copiedBranch: String?
    @State private var copyNoticeId = 0

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 10) {
                iconButton(showSidebar ? "파일 목록 접기" : "파일 목록 펼치기", "sidebar.left") {
                    withAnimation { showSidebar.toggle() }
                }
                .keyboardShortcut("s", modifiers: [.command, .control])
                if let input = store.input {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(input.title).font(.headline).lineLimit(1).truncationMode(.tail)
                            .tooltip(input.title)
                        HStack(spacing: 4) {
                            branchButton(input.baseRef, role: "base")
                            Text("←")
                            branchButton(input.headRef, role: "target")
                            Text("· 파일 \(input.files.count)개").lineLimit(1).fixedSize()
                        }
                        .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Picker("보기", selection: $store.viewMode) {
                ForEach(ViewMode.allCases) { m in Text(m.rawValue).tag(m) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 200)
            .tooltip("설명: 변경 설명만 · 리뷰: 문제사항과 PR 코멘트 · 통합: 모두")

            HStack(spacing: 4) {
                iconButton("홈 탭으로 이동 (⌘1). 이 리뷰는 탭에 그대로 남습니다.", "house") { tabs.selectHome() }
                if let pr = store.prURL, let url = URL(string: pr) {
                    iconButton("브라우저에서 PR 열기", "safari") { openURL(url) }
                }
                iconButton(refreshHelp, "arrow.clockwise") { store.refresh() }
                    .disabled(store.isAnalyzing || store.isLoadingDiff)
                SettingsLink { Image(systemName: "text.badge.star").frame(width: 28, height: 24) }
                    .buttonStyle(.borderless)
                    .tooltip("리뷰 프롬프트 편집 (⌘,)")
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
        .overlay(alignment: .bottomLeading) {
            if let copiedBranch {
                Label("브랜치명을 복사했습니다: \(copiedBranch)", systemImage: "checkmark.circle.fill")
                    .font(.callout).lineLimit(1).truncationMode(.middle)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(.regularMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.secondary.opacity(0.25)))
                    .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
                    .padding(.leading, 50)
                    .alignmentGuide(.bottom) { $0[.top] - 6 }   // just below the header
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
    }

    /// A branch name in the header; a click copies it and shows a short notice.
    private func branchButton(_ name: String, role: String) -> some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(name, forType: .string)
            copyNoticeId += 1
            let id = copyNoticeId
            withAnimation { copiedBranch = name }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                if copyNoticeId == id { withAnimation { copiedBranch = nil } }
            }
        } label: {
            Text(name).lineLimit(1).truncationMode(.middle).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .tooltip("클릭하면 \(role) 브랜치명 복사: \(name)")
    }

    private var refreshHelp: String {
        let what = store.prURL != nil ? "PR의 최신 커밋을 받아와" : "로컬 브랜치의 현재 상태로 diff를 다시 읽어 (git fetch는 하지 않음)"
        return "\(what) Claude로 다시 분석. 커밋이 바뀌었으면 새 리뷰로 시작하고 이전 리뷰는 최근 리뷰에 남습니다."
    }

    private func iconButton(_ help: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).frame(width: 28, height: 24) }
            .buttonStyle(.borderless)
            .tooltip(help)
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
        if store.isLoadingDiff {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(store.prURL != nil ? "PR의 최신 커밋을 받아오는 중…" : "최신 변경사항을 불러오는 중…")
                    .font(.callout.weight(.medium))
                Spacer()
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(.blue.opacity(0.08))
            Divider()
        } else if store.isAnalyzing {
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
                    .tooltip("진행 중인 Claude 분석 취소")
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
                    .tooltip("이 변경사항을 Claude로 분석")
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(.purple.opacity(0.08))
            Divider()
        } else if let err = store.analysisError {
            HStack {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(err).font(.callout).lineLimit(3).textSelection(.enabled)
                Spacer()
                Button("다시 시도") { if store.refreshFailed { store.refresh() } else { store.analyze() } }
                    .tooltip(store.refreshFailed ? "최신 변경사항을 다시 받아와 분석" : "같은 변경사항으로 Claude 분석을 다시 실행")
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
    /// Folded: only the title line and location. The fold button shows when `onToggleCollapsed` is set.
    var collapsed = false
    var onToggleCollapsed: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if let onToggleCollapsed {
                    Button(action: onToggleCollapsed) {
                        Image(systemName: "chevron.right")
                            .rotationEffect(.degrees(collapsed ? 0 : 90))
                            .frame(width: 12)
                    }
                    .buttonStyle(.borderless)
                    .tooltip(collapsed ? "펼치기" : "접기")
                }
                SeverityTag(severity: issue.severity)
                if let c = issue.category, !c.isEmpty {
                    Text(c).font(.caption).foregroundStyle(.secondary)
                }
                Text(issue.title).font(.callout.bold()).textSelection(.enabled).lineLimit(collapsed ? 1 : nil)
                Spacer()
                Button {
                    store.draftQuestion(about: "[\(issue.file)\(issue.line.map { ":\($0)" } ?? "")] \"\(issue.title)\" 문제에 대해: ")
                } label: { Image(systemName: "bubble.left") }
                .buttonStyle(.borderless).tooltip("이 문제에 대해 Claude에게 질문")
            }
            if let location {
                Button(action: { onOpen?() }) {
                    Text(location).font(.caption.monospaced()).underline(onOpen != nil)
                }
                .buttonStyle(.plain).foregroundStyle(.blue)
                .tooltip("이 위치의 diff 열기")
            }
            if !collapsed {
                Text(issue.description).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                if let impact = issue.impact, !impact.isEmpty {
                    labeled("영향", impact)
                }
                if let s = issue.suggestion, !s.isEmpty {
                    labeled("제안", s)
                }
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
