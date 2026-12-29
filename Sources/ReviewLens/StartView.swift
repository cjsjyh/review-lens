import SwiftUI
import AppKit
import ReviewCore

struct StartView: View {
    enum Mode: String, CaseIterable { case pr = "PR 주소", branches = "브랜치 비교" }

    @EnvironmentObject var store: ReviewStore
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var tabs: TabsModel
    @AppStorage("mode") private var mode: Mode = .pr
    @AppStorage("repoPath") private var repoPath = ""
    @AppStorage("prURL") private var prURL = ""
    @AppStorage("base") private var base = "main"
    @AppStorage("target") private var target = ""
    @State private var branchList: [String] = []


    var body: some View {
        HStack(spacing: 0) {
            formPane
            Divider()
            HistoryListView().frame(width: 380)
        }
    }

    private var formPane: some View {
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
                    TextField("PR 주소", text: $prURL, prompt: Text("https://github.com/owner/repo/pull/123"))
                }

                HStack {
                    TextField(mode == .pr ? "로컬 저장소 (선택)" : "로컬 저장소", text: $repoPath,
                              prompt: Text("/Users/.../my-repo"))
                    Button("선택…", action: chooseRepo)
                        .tooltip("로컬 git 저장소 폴더 선택")
                }
                if mode == .pr {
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
            .keyboardShortcut(.defaultAction)
            .disabled(!canStart || store.isLoadingDiff)
            .tooltip("변경사항을 불러와 Claude 분석 시작 (↩). 홈에서 시작하면 새 탭에서 열립니다.")
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: repoPath) { await loadBranches() }
    }

    @ViewBuilder private var toolWarnings: some View {
        VStack(alignment: .leading, spacing: 4) {
            if Shell.which("claude") == nil {
                Label("claude CLI를 찾을 수 없습니다. Claude Code를 설치하세요.", systemImage: "exclamationmark.circle")
            } else if let a = settings.account, !a.loggedIn {
                Label("claude CLI가 로그인되어 있지 않습니다. 터미널에서 claude auth login 후 다시 시도하세요.", systemImage: "exclamationmark.circle")
            }
            if mode == .pr && Shell.which("gh") == nil {
                Label("gh CLI를 찾을 수 없습니다. brew install gh 후 gh auth login 하세요.", systemImage: "exclamationmark.circle")
            }
        }
        .foregroundStyle(.orange)
        .font(.callout)
    }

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

    private var canStart: Bool {
        switch mode {
        case .pr: return PRReference.parse(prURL.trimmingCharacters(in: .whitespaces)) != nil
        case .branches: return !repoPath.isEmpty && !base.isEmpty && !target.isEmpty
        }
    }

    private func startReview() {
        let repo = repoPath.trimmingCharacters(in: .whitespaces)
        let expanded = (repo as NSString).expandingTildeInPath
        let store = tabs.reviewTarget(from: self.store)   // from the home tab: opens a new tab
        switch mode {
        case .pr:
            store.start(.pullRequest(url: prURL.trimmingCharacters(in: .whitespaces), repoPath: repo.isEmpty ? nil : expanded))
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
