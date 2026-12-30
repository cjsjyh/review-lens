import SwiftUI
import AppKit
import ReviewCore

struct StartView: View {
    enum Mode: String, CaseIterable { case pr = "PR 주소", select = "PR 선택", branches = "브랜치 비교" }

    static let prPageSize = 10

    @EnvironmentObject var store: ReviewStore
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var tabs: TabsModel
    @AppStorage("mode") private var mode: Mode = .pr
    @AppStorage("repoPath") private var repoPath = ""
    @AppStorage("prURL") private var prURL = ""   // one or more PR URLs, one per line
    @AppStorage("batchParallel") private var batchParallel = true
    @AppStorage("base") private var base = "main"
    @AppStorage("target") private var target = ""
    @State private var branchList: [String] = []

    // PR 선택 mode
    @AppStorage("prListRepo") private var prListRepo = ""   // owner/repo, kept between launches
    @State private var prList: [PRSummary] = []
    @State private var prListLimit = StartView.prPageSize
    @State private var isLoadingPRs = false
    @State private var prListError: String?
    @State private var selectedPRs: Set<String> = []   // PR URLs
    @State private var approvalFilter: PRApproval?     // nil = any
    @State private var assigneeFilter = AssigneeFilter.any


    var body: some View {
        HStack(spacing: 0) {
            formPane
            Divider()
            HistoryListView().frame(width: 380)
        }
    }

    /// Scrolls when the window is too short (e.g. a long PR list), otherwise stays centered.
    private var formPane: some View {
        GeometryReader { geo in
            ScrollView {
                formContent
                    .padding(40)
                    .frame(maxWidth: .infinity, minHeight: geo.size.height)
            }
        }
        .task(id: repoPath) { await loadBranches() }
        .task(id: mode == .select ? prListRepo : nil) {
            guard mode == .select else { return }
            try? await Task.sleep(for: .milliseconds(400))   // wait for typing to settle
            guard !Task.isCancelled else { return }
            await loadPRs(limit: Self.prPageSize)
        }
    }

    private var formContent: some View {
        VStack(spacing: 24) {
            VStack(spacing: 6) {
                Image(systemName: "text.magnifyingglass")
                    .font(.system(size: 44)).foregroundStyle(.tint)
                Text("ReviewLens").font(.largeTitle.bold())
                Text("변경사항을 이해하고, 문제가 될 곳을 찾아주는 코드 리뷰 도우미")
                    .foregroundStyle(.secondary)
            }

            Form {
                Picker("입력 방식", selection: $mode) {
                    ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)

                if mode == .pr {
                    prField
                    batchPicker
                }

                if mode == .select {
                    TextField("GitHub 저장소", text: $prListRepo, prompt: Text(verbatim: "owner/repo, 사내 GitHub은 host/owner/repo"))
                    prListSection
                    batchPicker
                }

                HStack {
                    TextField(mode == .branches ? "로컬 저장소" : "로컬 저장소 (선택)", text: $repoPath,
                              prompt: Text("/Users/.../my-repo"))
                    Button("선택…", action: chooseRepo)
                        .tooltip("로컬 git 저장소 폴더 선택")
                }
                if mode != .branches {
                    Text("로컬 저장소를 지정하면 Claude가 변경된 코드를 사용하는 다른 파일까지 살펴서 영향 범위를 더 정확히 찾습니다.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                if mode == .branches {
                    branchField("base 브랜치", text: $base)
                    branchField("target 브랜치", text: $target)
                    Text("git diff base...target (PR과 같은 방식) 으로 변경사항을 읽습니다. 저장소는 변경하지 않습니다.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                Picker("모델", selection: $settings.model) {
                    ForEach(AppSettings.models, id: \.id) { Text($0.label).tag($0.id) }
                }
                LabeledContent("리뷰 프롬프트") {
                    HStack {
                        Text(settings.isCustomPrompt ? "사용자 지정" : "기본").foregroundStyle(.secondary)
                        SettingsLink { Text("편집…") }
                    }
                }
            }
            .formStyle(.grouped)
            .frame(maxWidth: 620)
            .fixedSize(horizontal: false, vertical: true)

            if let err = store.loadError {
                Label(err, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
                    .frame(maxWidth: 620, alignment: .leading)
            }
            toolWarnings

            Button {
                startReview()
            } label: {
                if store.isLoadingDiff {
                    ProgressView().controlSize(.small).padding(.horizontal, 30)
                } else {
                    Text("리뷰 시작").padding(.horizontal, 20)
                }
            }
            .controlSize(.large)
            .buttonStyle(.borderedProminent)
            // In the PR field plain ↩ adds a line, so start with ⌘↩ there.
            .keyboardShortcut(mode == .pr ? KeyboardShortcut(.return, modifiers: .command) : .defaultAction)
            .disabled(!canStart || store.isLoadingDiff)
            .tooltip("변경사항을 불러와 Claude 분석 시작 (\(mode == .pr ? "⌘↩" : "↩")). 홈에서 시작하면 새 탭에서 열리고, PR이 여러 개면 PR마다 탭이 열립니다.")
        }
    }

    @ViewBuilder private var toolWarnings: some View {
        VStack(alignment: .leading, spacing: 4) {
            if Shell.which("claude") == nil {
                Label("claude CLI를 찾을 수 없습니다. Claude Code를 설치하세요.", systemImage: "exclamationmark.circle")
            } else if let a = settings.account, !a.loggedIn {
                Label("claude CLI가 로그인되어 있지 않습니다. 터미널에서 claude auth login 후 다시 시도하세요.", systemImage: "exclamationmark.circle")
            }
            if mode != .branches && Shell.which("gh") == nil {
                Label("gh CLI를 찾을 수 없습니다. brew install gh 후 gh auth login 하세요.", systemImage: "exclamationmark.circle")
            }
        }
        .foregroundStyle(.orange)
        .font(.callout)
    }

    private var prField: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("PR 주소")
                Spacer()
                if !invalidPRLines.isEmpty {
                    Text("잘못된 주소 \(invalidPRLines.count)개").font(.caption).foregroundStyle(.red)
                        .tooltip(invalidPRLines.joined(separator: "\n"))
                }
                if prURLs.count > 1 {
                    Text("PR \(prURLs.count)개").font(.caption).foregroundStyle(.secondary)
                }
            }
            TextEditor(text: $prURL)
                .font(.body.monospaced())
                .autocorrectionDisabled()
                .scrollContentBackground(.hidden)
                .padding(4)
                .frame(height: 76)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.secondary.opacity(0.25)))
                .overlay(alignment: .topLeading) {
                    if prURL.isEmpty {
                        Text(verbatim: "https://github.com/owner/repo/pull/123\n여러 개는 한 줄에 하나씩 입력")
                            .font(.body.monospaced())
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 9).padding(.vertical, 4)
                            .allowsHitTesting(false)
                    }
                }
        }
    }

    /// Whitespace/newline-separated entries of the PR field.
    private var prEntries: [String] {
        prURL.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
    }

    /// Valid PR URLs, duplicates removed, in input order.
    private var prURLs: [String] {
        var seen = Set<String>()
        return prEntries.compactMap { PRReference.parse($0) != nil ? $0 : nil }
            .filter { seen.insert(PRReference.parse($0)!.canonicalURL).inserted }
    }

    private var invalidPRLines: [String] { prEntries.filter { PRReference.parse($0) == nil } }

    private func branchField(_ title: String, text: Binding<String>) -> some View {
        HStack {
            TextField(title, text: text)
            Menu {
                ForEach(branchList, id: \.self) { b in Button(b) { text.wrappedValue = b } }
            } label: { Image(systemName: "chevron.down") }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .tooltip("로컬 브랜치 목록에서 선택")
            .disabled(branchList.isEmpty)
        }
    }

    private var batchPicker: some View {
        Picker("여러 PR 실행", selection: $batchParallel) {
            Text("동시에 (병렬)").tag(true)
            Text("하나씩 (순차)").tag(false)
        }
        .pickerStyle(.segmented)
        .tooltip("PR을 여러 개 리뷰할 때 적용됩니다. 병렬: 모두 한 번에 분석합니다. 순차: 앞 리뷰가 끝나면 다음 리뷰를 시작합니다.")
    }

    // MARK: - PR 선택

    enum AssigneeFilter: Hashable {
        case any, none, login(String)
    }

    /// Assignees of the loaded PRs, for the filter menu.
    private var assigneeLogins: [String] {
        Set(prList.flatMap(\.assigneeLogins)).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    /// The assignee filter in effect: a login that is no longer in the list (other repo, refreshed) counts as "any".
    private var activeAssigneeFilter: AssigneeFilter {
        if case .login(let l) = assigneeFilter, !assigneeLogins.contains(l) { return .any }
        return assigneeFilter
    }

    private var isFilteringPRs: Bool { approvalFilter != nil || activeAssigneeFilter != .any }

    /// Loaded PRs that pass the filters. Selection and "start" only ever act on these.
    private var visiblePRs: [PRSummary] {
        let assignee = activeAssigneeFilter
        return prList.filter { pr in
            if let approvalFilter, pr.approval != approvalFilter { return false }
            switch assignee {
            case .any: return true
            case .none: return pr.assigneeLogins.isEmpty
            case .login(let l): return pr.assigneeLogins.contains(l)
            }
        }
    }

    private var prFilterBar: some View {
        HStack(spacing: 8) {
            Picker("승인 상태", selection: $approvalFilter) {
                Text("승인 상태: 전체").tag(PRApproval?.none)
                Divider()
                ForEach(PRApproval.allCases, id: \.self) { Text($0.label).tag(PRApproval?.some($0)) }
            }
            .tooltip("승인됨: 리뷰어가 Approve한 PR · 변경 요청: Request changes를 받은 PR · 승인 전: 그 외")
            Picker("담당자", selection: Binding(get: { activeAssigneeFilter }, set: { assigneeFilter = $0 })) {
                Text("담당자: 전체").tag(AssigneeFilter.any)
                Text("담당자 없음").tag(AssigneeFilter.none)
                if !assigneeLogins.isEmpty { Divider() }
                ForEach(assigneeLogins, id: \.self) { Text(verbatim: $0).tag(AssigneeFilter.login($0)) }
            }
            .tooltip("PR의 Assignee로 거릅니다")
            if isFilteringPRs {
                Button("필터 해제") { approvalFilter = nil; assigneeFilter = .any }.buttonStyle(.link)
            }
            Spacer()
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .fixedSize(horizontal: false, vertical: true)
        .controlSize(.small)
    }

    private var prListSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("열린 PR")
                if !prList.isEmpty {
                    Text(isFilteringPRs
                         ? "\(selectedPRURLs.count)/\(visiblePRs.count) 선택 · 전체 \(prList.count)개 중"
                         : "\(selectedPRURLs.count)/\(prList.count) 선택")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if isLoadingPRs { ProgressView().controlSize(.small) }
                if !visiblePRs.isEmpty {
                    Button(allPRsSelected ? "선택 해제" : "모두 선택") {
                        let urls = visiblePRs.map(\.url)
                        if allPRsSelected { selectedPRs.subtract(urls) } else { selectedPRs.formUnion(urls) }
                    }
                    .buttonStyle(.link)
                }
                Button { Task { await loadPRs(limit: prListLimit) } } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless)
                    .disabled(RepoReference.parse(prListRepo) == nil || isLoadingPRs)
                    .tooltip("PR 목록 새로고침")
            }
            if let prListError {
                Text(prListError).font(.caption).foregroundStyle(.red).textSelection(.enabled)
            }
            if !prList.isEmpty { prFilterBar }
            if prList.isEmpty {
                Text(prListPlaceholder)
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 60)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(visiblePRs) { pr in prRow(pr) }
                        if visiblePRs.isEmpty {
                            Text(prList.count >= prListLimit
                                 ? "불러온 PR \(prList.count)개 중에는 조건에 맞는 PR이 없습니다. 더 불러와 보세요."
                                 : "조건에 맞는 PR이 없습니다.")
                                .font(.callout).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity).padding(.vertical, 20)
                        }
                        if prList.count >= prListLimit {
                            Button {
                                Task { await loadPRs(limit: prListLimit + Self.prPageSize) }
                            } label: {
                                Text(isLoadingPRs ? "불러오는 중…" : "더 불러오기").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderless)
                            .disabled(isLoadingPRs)
                            .padding(.vertical, 8)
                        }
                    }
                }
                .frame(height: 240)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.secondary.opacity(0.25)))
            }
        }
    }

    private func prRow(_ pr: PRSummary) -> some View {
        let isOn = Binding(
            get: { selectedPRs.contains(pr.url) },
            set: { if $0 { selectedPRs.insert(pr.url) } else { selectedPRs.remove(pr.url) } }
        )
        return Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(verbatim: "#\(pr.number)").foregroundStyle(.secondary).monospacedDigit()
                    Text(verbatim: pr.title).lineLimit(1).truncationMode(.tail)
                    if pr.isDraft {
                        Text("Draft").font(.caption2.bold()).foregroundStyle(.secondary)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Capsule().strokeBorder(Color.secondary.opacity(0.5)))
                    }
                    if pr.approval != .pending {
                        Label(pr.approval.label, systemImage: pr.approval == .approved ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                            .font(.caption2).foregroundStyle(pr.approval == .approved ? .green : .orange)
                            .fixedSize()
                    }
                }
                Text(verbatim: "\(pr.author?.login ?? "?") · \(pr.headRefName) · \(pr.updatedAt.formatted(.relative(presentation: .named)))"
                     + (pr.assigneeLogins.isEmpty ? "" : " · 담당 " + pr.assigneeLogins.joined(separator: ", ")))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .toggleStyle(.checkbox)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .tooltip(pr.url)
    }

    private var allPRsSelected: Bool { !visiblePRs.isEmpty && visiblePRs.allSatisfy { selectedPRs.contains($0.url) } }

    private var prListPlaceholder: String {
        if isLoadingPRs { return "PR 목록을 불러오는 중…" }
        if prListRepo.trimmingCharacters(in: .whitespaces).isEmpty { return "저장소를 입력하면 최근 PR을 불러옵니다." }
        if RepoReference.parse(prListRepo) == nil { return "저장소 형식: owner/repo, host/owner/repo 또는 저장소 주소" }
        return prListError == nil ? "열린 PR이 없습니다." : ""
    }

    /// Selected PRs in list order (newest first). A pick hidden by the filters is not reviewed.
    private var selectedPRURLs: [String] { visiblePRs.map(\.url).filter(selectedPRs.contains) }

    private func loadPRs(limit: Int) async {
        guard let repo = RepoReference.parse(prListRepo) else {
            prList = []; selectedPRs = []; prListError = nil
            return
        }
        isLoadingPRs = true
        defer { isLoadingPRs = false }
        do {
            let list = try await PRList.open(repo, limit: limit)
            // The repo field may have changed while loading.
            guard RepoReference.parse(prListRepo) == repo else { return }
            prList = list
            prListLimit = limit
            selectedPRs.formIntersection(list.map(\.url))   // drops picks from another repo or closed PRs
            prListError = nil
        } catch {
            guard RepoReference.parse(prListRepo) == repo else { return }
            prList = []
            selectedPRs = []
            prListError = error.localizedDescription
        }
    }

    private var canStart: Bool {
        switch mode {
        case .pr: return !prURLs.isEmpty && invalidPRLines.isEmpty
        case .select: return !selectedPRURLs.isEmpty
        case .branches: return !repoPath.isEmpty && !base.isEmpty && !target.isEmpty
        }
    }

    private func startReview() {
        let repo = repoPath.trimmingCharacters(in: .whitespaces)
        let expanded = (repo as NSString).expandingTildeInPath
        if mode == .select || (mode == .pr && prURLs.count > 1) {
            tabs.startBatch(urls: mode == .select ? selectedPRURLs : prURLs, repoPath: repo.isEmpty ? nil : expanded,
                            parallel: batchParallel, from: self.store)
            return
        }
        let store = tabs.reviewTarget(from: self.store)   // from the home tab: opens a new tab
        switch mode {
        case .pr:
            store.start(.pullRequest(url: prURLs[0], repoPath: repo.isEmpty ? nil : expanded))
        case .select:
            break   // handled by startBatch above
        case .branches:
            store.start(.branches(repoPath: expanded, base: base.trimmingCharacters(in: .whitespaces),
                                  target: target.trimmingCharacters(in: .whitespaces)))
        }
    }

    private func chooseRepo() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "선택"
        if panel.runModal() == .OK, let url = panel.url { repoPath = url.path }
    }

    private func loadBranches() async {
        let path = (repoPath as NSString).expandingTildeInPath
        guard !path.isEmpty else { branchList = []; return }
        branchList = await DiffLoader.branches(repoPath: path)
    }
}
