import SwiftUI
import AppKit
import ReviewCore

/// Issue list with checkboxes; selected issues are posted with `PRCommentBar`.
/// `embedded`: rendered inside the summary scroll view (통합 mode) instead of as its own page (리뷰 mode).
struct IssueReviewPanel: View {
    @EnvironmentObject var store: ReviewStore
    var embedded = false
    @State private var severityFilter: Severity?

    private var visible: [AnchoredIssue] {
        store.anchoredIssues.filter { severityFilter == nil || $0.issue.severity == severityFilter }
    }

    var body: some View {
        if embedded {
            content
        } else {
            ScrollView {
                content.padding(24).frame(maxWidth: 900, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if store.result == nil {
                Text(store.isAnalyzing ? "분석이 끝나면 문제사항이 여기에 표시됩니다." : "분석 결과가 없습니다.")
                    .foregroundStyle(.secondary)
            } else if store.anchoredIssues.isEmpty {
                Text("Claude가 특별한 문제를 찾지 못했습니다.").foregroundStyle(.secondary)
            }
            ForEach(visible) { item in
                IssueSelectRow(item: item)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Label("발생할 수 있는 문제 (\(store.anchoredIssues.count))", systemImage: "exclamationmark.triangle")
                .font(embedded ? .headline : .title3.bold())
            Spacer()
            if !store.anchoredIssues.isEmpty {
                Picker("", selection: $severityFilter) {
                    Text("전체").tag(Severity?.none)
                    ForEach(Severity.allCases, id: \.self) { s in
                        Text("\(s.label) \(store.anchoredIssues.filter { $0.issue.severity == s }.count)").tag(Severity?.some(s))
                    }
                }
                .pickerStyle(.segmented)
                .fixedSize()
                Button(allVisibleCollapsed ? "모두 펼치기" : "모두 접기") {
                    let ids = Set(visible.map(\.id))
                    if allVisibleCollapsed { store.collapsedIssueIds.subtract(ids) } else { store.collapsedIssueIds.formUnion(ids) }
                }
                .buttonStyle(.borderless)
                .disabled(visible.isEmpty)
                .tooltip(allVisibleCollapsed ? "보이는 문제사항의 내용을 모두 펼치기" : "보이는 문제사항을 제목만 남기고 모두 접기")
                Button(allVisibleSelected ? "선택 해제" : "전체 선택") {
                    let ids = Set(visible.map(\.id))
                    if allVisibleSelected { store.selectedIssueIds.subtract(ids) } else { store.selectedIssueIds.formUnion(ids) }
                }
                .buttonStyle(.borderless)
                .tooltip(allVisibleSelected ? "보이는 문제사항 선택 해제" : "보이는 문제사항 모두 선택")
            }
        }
    }

    private var allVisibleCollapsed: Bool {
        !visible.isEmpty && visible.allSatisfy { store.collapsedIssueIds.contains($0.id) }
    }

    private var allVisibleSelected: Bool {
        !visible.isEmpty && visible.allSatisfy { store.selectedIssueIds.contains($0.id) }
    }

}

/// Bottom bar of the review pane in every view mode (설명 · 리뷰 · 통합): posts the selected issues,
/// or just a main comment / approval, as a PR review.
struct PRCommentBar: View {
    @EnvironmentObject var store: ReviewStore
    @State private var confirmPost = false

    var body: some View {
        let selected = store.selectedItems
        let inline = selected.filter { store.isInline($0) }.count
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text("선택 \(selected.count)건").font(.callout.weight(.medium))
                if !selected.isEmpty {
                    Text("· 코드 줄 코멘트 \(inline) · 리뷰 본문 \(selected.count - inline)")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("마크다운 복사") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(store.selectedCommentsMarkdown(), forType: .string)
                }
                .disabled(selected.isEmpty)
                .tooltip("선택한 문제사항을 마크다운으로 클립보드에 복사")
                Button {
                    confirmPost = true
                } label: {
                    if store.isPosting { ProgressView().controlSize(.small).padding(.horizontal, 20) }
                    else { Label("PR 코멘트로 등록", systemImage: "paperplane") }
                }
                .buttonStyle(.borderedProminent)
                .disabled(store.prURL == nil || store.isPosting)
                .tooltip(store.prURL == nil ? "PR 주소로 시작한 리뷰에서만 등록할 수 있습니다." : "메인 코멘트·리뷰 종류·코드 코멘트를 확인하고 등록")
            }
            if store.prURL == nil && !store.anchoredIssues.isEmpty {
                Text("브랜치 비교 모드에서는 PR 코멘트를 등록할 수 없습니다. 마크다운 복사를 사용하세요.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            switch store.postResult {
            case .success(let url, let count, let event, let moved)?:
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text(count > 0 ? "\(event.label) 리뷰를 등록했습니다. (코멘트 \(count)건)" : "\(event.label) 리뷰를 등록했습니다.")
                    if moved > 0 {
                        Text("PR이 변경되어 \(moved)건은 본문에 넣었습니다.").foregroundStyle(.secondary)
                    }
                    if let u = URL(string: url) { Link("PR에서 보기", destination: u) }
                }
                .font(.callout)
            case .failure(let msg)?:
                Label(msg, systemImage: "xmark.octagon.fill").foregroundStyle(.red).font(.callout)
                    .textSelection(.enabled)
            case nil:
                EmptyView()
            }
        }
        .sheet(isPresented: $confirmPost) {
            PostReviewSheet().environmentObject(store)
        }
    }
}

struct IssueSelectRow: View {
    @EnvironmentObject var store: ReviewStore
    let item: AnchoredIssue
    @State private var editing = false

    private var isSelected: Binding<Bool> {
        Binding(
            get: { store.selectedIssueIds.contains(item.id) },
            set: { on in if on { store.selectedIssueIds.insert(item.id) } else { store.selectedIssueIds.remove(item.id) } }
        )
    }

    private var draft: Binding<String> {
        Binding(get: { store.commentBody(for: item.issue) }, set: { store.commentDrafts[item.id] = $0 })
    }

    private var isCollapsed: Bool { store.collapsedIssueIds.contains(item.id) }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Toggle("", isOn: isSelected).toggleStyle(.checkbox).labelsHidden().padding(.top, 10)
            VStack(alignment: .leading, spacing: 6) {
                IssueCard(issue: item.issue, location: locationText, onOpen: { store.navigate(to: item) },
                          collapsed: isCollapsed) {
                    if isCollapsed { store.collapsedIssueIds.remove(item.id) } else { store.collapsedIssueIds.insert(item.id) }
                }
                if !isCollapsed {
                HStack(spacing: 8) {
                    if store.postedIssueIds.contains(item.id) {
                        Label("등록됨", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                    }
                    Text(store.isInline(item) ? "코드 줄에 코멘트" : "리뷰 본문에 포함 (diff 밖 위치)")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(editing ? "코멘트 편집 닫기" : "코멘트 편집") { editing.toggle() }
                        .buttonStyle(.borderless)
                        .tooltip("PR에 등록될 코멘트 문구 편집")
                }
                .font(.caption)
                if editing {
                    TextEditor(text: draft)
                        .font(.system(size: 12, design: .monospaced))
                        .frame(minHeight: 110)
                        .padding(4)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
                    HStack {
                        Spacer()
                        Button("기본값으로") { store.commentDrafts[item.id] = nil }
                            .buttonStyle(.borderless).font(.caption)
                            .tooltip("편집한 내용을 버리고 자동 생성된 코멘트로 되돌리기")
                    }
                }
                }
            }
        }
        .opacity(store.postedIssueIds.contains(item.id) && !isSelected.wrappedValue ? 0.6 : 1)
    }

    private var locationText: String {
        let line = item.issue.line.map { ":\($0)" } ?? ""
        if case .external = item.anchor { return "\(item.issue.file)\(line)  (변경 범위 밖)" }
        return "\(item.issue.file)\(line)"
    }
}

/// Final check before posting: review type, main comment, and every selected comment, all editable.
struct PostReviewSheet: View {
    @EnvironmentObject var store: ReviewStore
    @Environment(\.dismiss) private var dismiss
    @State private var event: ReviewEvent = .comment

    private var body_: Binding<String> {
        Binding(get: { store.reviewBodyDraft ?? PRCommenter.defaultReviewBody(count: store.selectedItems.count) },
                set: { store.reviewBodyDraft = $0 })
    }

    private var canPost: Bool {
        event == .approve || !store.selectedItems.isEmpty
            || !body_.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        let selected = store.selectedItems
        let inline = selected.filter { store.isInline($0) }
        let general = selected.filter { !store.isInline($0) }
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("PR 리뷰 등록").font(.title3.bold())
                Text(store.input?.title ?? store.prURL ?? "").font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("리뷰 종류").font(.headline)
                        Picker("", selection: $event) {
                            ForEach(ReviewEvent.allCases, id: \.self) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.radioGroup)
                        .labelsHidden()
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("메인 코멘트").font(.headline)
                            Spacer()
                            Button("기본값으로") { store.reviewBodyDraft = nil }
                                .buttonStyle(.borderless).font(.caption)
                                .tooltip("편집한 내용을 버리고 자동 생성된 메인 코멘트로 되돌리기")
                                .disabled(store.reviewBodyDraft == nil)
                        }
                        editor(body_, minHeight: 90)
                        if !general.isEmpty {
                            Text("코드 줄에 달 수 없는 \(general.count)건은 메인 코멘트 아래에 이어서 붙습니다.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }

                    if !selected.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("코멘트 \(selected.count)건 · 코드 줄 \(inline.count) · 메인 코멘트에 포함 \(general.count)")
                                .font(.headline)
                            ForEach(inline + general) { item in commentEditor(item) }
                        }
                    } else {
                        Text("선택한 문제사항이 없습니다. 메인 코멘트만 등록됩니다.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                .padding(16)
            }
            Divider()
            HStack {
                Text("등록된 리뷰는 PR 참여자에게 보입니다.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("취소") { dismiss() }.keyboardShortcut(.cancelAction).tooltip("등록하지 않고 닫기 (esc)")
                Button("\(event.label)로 등록") {
                    store.postReview(body: body_.wrappedValue, event: event)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .tint(event == .requestChanges ? .red : event == .approve ? .green : .accentColor)
                .tooltip("메인 코멘트와 선택한 코멘트를 PR 리뷰로 등록")
                .disabled(!canPost)
            }
            .padding(16)
        }
        .frame(minWidth: 680, idealWidth: 760, minHeight: 520, idealHeight: 720)
    }

    private func editor(_ text: Binding<String>, minHeight: CGFloat) -> some View {
        TextEditor(text: text)
            .font(.system(size: 12, design: .monospaced))
            .scrollContentBackground(.hidden)
            .padding(6)
            .frame(minHeight: minHeight)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
    }

    private func commentEditor(_ item: AnchoredIssue) -> some View {
        let draft = Binding(get: { store.commentBody(for: item.issue) },
                            set: { store.commentDrafts[item.id] = $0 })
        let line = item.issue.line.map { ":\($0)" } ?? ""
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                SeverityTag(severity: item.issue.severity)
                Text("\(item.issue.file)\(line)").font(.caption.monospaced()).lineLimit(1).truncationMode(.head)
                Text(store.isInline(item) ? "코드 줄" : "메인 코멘트에 포함")
                    .font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Button("기본값으로") { store.commentDrafts[item.id] = nil }
                    .buttonStyle(.borderless).font(.caption)
                    .tooltip("편집한 내용을 버리고 자동 생성된 코멘트로 되돌리기")
                    .disabled(store.commentDrafts[item.id] == nil)
                Button { store.selectedIssueIds.remove(item.id) } label: { Image(systemName: "xmark.circle") }
                    .buttonStyle(.borderless).tooltip("이 코멘트는 등록하지 않음")
            }
            editor(draft, minHeight: 100)
        }
    }
}
