import Foundation
import SwiftUI
import ReviewCore

enum SidebarItem: Hashable {
    case overview
    case file(Int)
}

enum ViewMode: String, CaseIterable, Identifiable {
    case explain = "설명"
    case review = "리뷰"
    case combined = "통합"
    var id: String { rawValue }
    var showsExplanations: Bool { self != .review }
    var showsIssues: Bool { self != .explain }
}

enum PostResult: Equatable {
    /// `moved`: comments put in the review body because the PR changed after the review was loaded.
    case success(url: String, count: Int, event: ReviewEvent, moved: Int)
    case failure(String)
}

struct ChatMessage: Identifiable, Equatable {
    enum Role { case user, assistant }
    let id = UUID()
    let role: Role
    var text: String
    var activity: [String] = []
    var isError = false
}

/// Collects streamed Claude events off the main thread until the UI picks them up.
final class StreamBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var text = ""
    private var activity: [String] = []
    private var flushScheduled = false

    /// Adds an event. Returns true when the caller should schedule a flush (none pending yet).
    func add(_ event: ClaudeEvent) -> Bool {
        lock.withLock {
            switch event {
            case .textDelta(let t): text += t
            case .toolUse(let t): activity.append(t)
            }
            if flushScheduled { return false }
            flushScheduled = true
            return true
        }
    }

    func take() -> (String, [String]) {
        lock.withLock {
            defer { text = ""; activity = []; flushScheduled = false }
            return (text, activity)
        }
    }
}

struct AnchoredIssue: Identifiable, Hashable {
    let issue: ReviewIssue
    let anchor: IssueAnchor
    var id: String { issue.id }
}

@MainActor
final class ReviewStore: ObservableObject {
    let id = UUID()

    // Input / diff
    @Published var input: ReviewInput? {
        didSet {
            syntaxCache = [:]
            fileContexts = [:]; contextTokens = [:]; contextRequested = []; gapExpansion = [:]
            contextGeneration += 1
        }
    }
    @Published var isLoadingDiff = false
    /// Waiting its turn in a sequential batch: the PR URL it will review.
    @Published var queuedURL: String?

    /// Syntax tokens per hunk id → line id. Not published: filled lazily while rendering.
    private var syntaxCache: [String: [Int: [SyntaxToken]]] = [:]

    func syntaxTokens(file: DiffFile, hunk: Hunk) -> [Int: [SyntaxToken]] {
        if let cached = syntaxCache[hunk.id] { return cached }
        var out: [Int: [SyntaxToken]] = [:]
        if let lang = SyntaxLanguage.forPath(file.path) {
            // Highlight the old and new sides separately so a block comment opened on one
            // side doesn't bleed into the other.
            for side in [LineKind.deleted, .added] {
                let lines = hunk.lines.filter { $0.kind == .context || $0.kind == side }
                let tokens = SyntaxHighlighter.highlight(lines: lines.map(\.text), language: lang)
                for (l, t) in zip(lines, tokens) where l.kind == side || side == .added {
                    out[l.id] = t
                }
            }
        }
        syntaxCache[hunk.id] = out
        return out
    }

    // Code around the hunks, shown on demand.
    struct GapExpansion: Equatable {
        var top = 0       // lines revealed below the hunk above the gap
        var bottom = 0    // lines revealed above the hunk below the gap
    }
    static let expandStep = 20
    /// Head version of each changed file, by file id. Missing when it could not be fetched.
    @Published private(set) var fileContexts: [Int: FileContext] = [:]
    @Published private(set) var gapExpansion: [String: GapExpansion] = [:]
    /// Changes whenever the diff does, so views know to ask for the file again.
    private(set) var contextGeneration = 0
    private var contextRequested: Set<Int> = []
    private var contextTokens: [Int: [[SyntaxToken]]] = [:]

    /// Fetches the whole file once so the code above, between and below its hunks can be expanded.
    func loadContext(for file: DiffFile) {
        guard let input, FileContentLoader.canExpand(file), contextRequested.insert(file.id).inserted else { return }
        let generation = contextGeneration
        Task {
            guard let lines = await FileContentLoader.headLines(of: file, input: input) else { return }
            let built = await Task.detached { () -> (FileContext, [[SyntaxToken]])? in
                guard let context = FileContext(file: file, lines: lines) else { return nil }
                let tokens = SyntaxLanguage.forPath(file.path).map { SyntaxHighlighter.highlight(lines: lines, language: $0) }
                return (context, tokens ?? [])
            }.value
            guard let built, generation == contextGeneration else { return }
            contextTokens[file.id] = built.1
            fileContexts[file.id] = built.0
        }
    }

    func contextTokens(fileId: Int, newLine: Int) -> [SyntaxToken] {
        guard let tokens = contextTokens[fileId], newLine >= 1, newLine <= tokens.count else { return [] }
        return tokens[newLine - 1]
    }

    /// How many lines of `gap` are shown at its top and bottom.
    func expansion(of gap: ContextGap) -> GapExpansion {
        var e = gapExpansion[gap.id] ?? GapExpansion()
        e.top = min(e.top, gap.count)
        e.bottom = min(e.bottom, gap.count - e.top)
        return e
    }

    /// Continues the code downward from the hunk above the gap.
    func expandDown(_ gap: ContextGap) {
        var e = expansion(of: gap); e.top += Self.expandStep; gapExpansion[gap.id] = e
    }

    /// Continues the code upward from the hunk below the gap.
    func expandUp(_ gap: ContextGap) {
        var e = expansion(of: gap); e.bottom += Self.expandStep; gapExpansion[gap.id] = e
    }

    func expandAll(_ gap: ContextGap) {
        var e = expansion(of: gap)
        if gap.hasHunkBelow { e.bottom = gap.count - e.top } else { e.top = gap.count }
        gapExpansion[gap.id] = e
    }

    @Published var loadError: String?

    // Analysis
    @Published var result: ReviewResult?
    @Published var isAnalyzing = false
    @Published var analysisStartedAt: Date?
    @Published var analysisActivity: [String] = []
    @Published var analysisError: String?
    /// The last refresh failed while re-fetching the diff, so "retry" should fetch again.
    @Published var refreshFailed = false

    // Navigation
    @Published var selection: SidebarItem? = .overview
    @Published var scrollTarget: String?

    // View mode
    @Published var viewMode: ViewMode = ViewMode(rawValue: UserDefaults.standard.string(forKey: "viewMode") ?? "") ?? .combined {
        didSet { UserDefaults.standard.set(viewMode.rawValue, forKey: "viewMode") }
    }

    // PR comments
    @Published var selectedIssueIds: Set<String> = []
    /// Issues folded down to their title line in the issue list.
    @Published var collapsedIssueIds: Set<String> = []
    @Published var commentDrafts: [String: String] = [:] { didSet { scheduleSave() } }
    @Published var postedIssueIds: Set<String> = []
    @Published var isPosting = false
    /// Main review comment typed in the post sheet; nil = the default text.
    @Published var reviewBodyDraft: String?
    @Published var postResult: PostResult?

    // Chat
    @Published var chat: [ChatMessage] = [] { didSet { scheduleSave() } }
    @Published var chatDraft = ""
    @Published var isAsking = false
    @Published var showChat = UserDefaults.standard.object(forKey: "showChat") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showChat, forKey: "showChat") }
    }

    // File list: filter + reviewed
    @Published var fileFilterText = ""
    @Published var fileFilterIsRegex = false
    @Published var hiddenFilePaths: Set<String> = []     // unchecked in the file picker
    @Published var reviewedPaths: Set<String> = [] { didSet { scheduleSave() } }

    // History (this tab's record)
    private(set) var currentRecordId: UUID? {
        didSet { HistoryCenter.shared.markOpen(currentRecordId, replacing: oldValue) }
    }

    private(set) var sessionId: String?
    private var analysisTask: Task<Void, Never>?
    private var loadTask: Task<Void, Never>?
    private var chatTask: Task<Void, Never>?

    // Derived lookups, rebuilt when the result changes.
    private(set) var notesByHunk: [String: HunkNote] = [:]
    private(set) var anchoredIssues: [AnchoredIssue] = []
    private(set) var issuesByLine: [String: [Int: [ReviewIssue]]] = [:]   // hunkId -> lineIndex -> issues
    private(set) var issuesByHunk: [String: [ReviewIssue]] = [:]
    private(set) var issuesByFile: [Int: [ReviewIssue]] = [:]               // file-level only
    private(set) var issueCountByFile: [Int: Int] = [:]

    var service: ClaudeService { AppSettings.shared.service }

    /// Tab title; shows progress so running tabs are easy to spot.
    var tabTitle: String {
        if let queuedURL { return "대기 중: " + Self.shortPRLabel(queuedURL) }
        guard let input else { return isLoadingDiff ? "불러오는 중…" : "새 리뷰" }
        let mark = isAnalyzing ? "⏳ " : (isAsking ? "💬 " : "")
        return mark + input.title
    }

    /// Short label for the tab bar (status is shown as an icon there).
    var tabLabel: String {
        if let queuedURL { return Self.shortPRLabel(queuedURL) }
        guard let input else { return isLoadingDiff ? "불러오는 중…" : "새 리뷰" }
        return input.title
    }

    /// "repo#123" for a PR URL, else the URL itself.
    static func shortPRLabel(_ url: String) -> String {
        guard let ref = PRReference.parse(url) else { return url }
        return "\(ref.repo)#\(ref.number)"
    }

    /// Stops running Claude processes (tab closed).
    func shutdown() {
        queuedURL = nil
        loadTask?.cancel()
        analysisTask?.cancel()
        chatTask?.cancel()
        saveNow()
        currentRecordId = nil
    }

    // MARK: - Flow

    @discardableResult
    func start(_ source: ReviewSource) -> Task<Void, Never> {
        reset()
        queuedURL = nil
        isLoadingDiff = true
        loadTask?.cancel()
        let task = Task {
            do {
                let loaded = try await DiffLoader.load(source)
                guard !Task.isCancelled else { isLoadingDiff = false; return }   // tab closed meanwhile
                input = loaded
                currentRecordId = UUID()
                isLoadingDiff = false
                saveNow()
                analyze()
            } catch {
                isLoadingDiff = false
                loadError = error.localizedDescription
            }
        }
        loadTask = task
        return task
    }

    /// Starts a review and returns once loading and the first analysis have finished, failed or been
    /// cancelled (e.g. the tab was closed). Used to run a batch one review at a time.
    func startAndWait(_ source: ReviewSource) async {
        await start(source).value
        await analysisTask?.value
    }

    /// Re-fetches the PR / branch diff, then analyzes it. If the head commit or diff changed, the old
    /// review stays in history and this tab continues as a new review of the latest changes.
    func refresh() {
        guard let current = input, !isLoadingDiff else { return }
        analysisTask?.cancel()
        isAnalyzing = false
        analysisError = nil
        refreshFailed = false
        isLoadingDiff = true
        Task {
            do {
                let loaded = try await DiffLoader.load(current.source)
                isLoadingDiff = false
                // The tab may have been reset or switched to another review meanwhile.
                guard self.input?.source == current.source, self.input?.headSha == current.headSha else { return }
                if loaded.headSha != current.headSha || loaded.rawDiff != current.rawDiff {
                    saveNow()
                    reset()
                    input = loaded
                    currentRecordId = UUID()
                    saveNow()
                }   // else same commit: keep this review's marks, drafts and chat
                analyze()
            } catch {
                isLoadingDiff = false
                refreshFailed = true
                analysisError = "최신 변경사항을 불러오지 못했습니다: \(error.localizedDescription)"
            }
        }
    }

    func analyze() {
        guard let input else { return }
        refreshFailed = false
        analysisTask?.cancel()
        result = nil
        rebuildIndex()
        analysisError = nil
        analysisActivity = []
        isAnalyzing = true
        analysisStartedAt = Date()
        let service = self.service

        analysisTask = Task {
            do {
                let (res, sid) = try await service.analyze(input) { [weak self] event in
                    guard case .toolUse(let t) = event else { return }
                    DispatchQueue.main.async { self?.analysisActivity.append(t) }
                }
                self.result = res
                self.sessionId = sid
                self.selectedIssueIds = []
                self.collapsedIssueIds = []
                self.commentDrafts = [:]
                self.reviewBodyDraft = nil
                self.rebuildIndex()
                self.saveNow()
            } catch is CancellationError {
                self.analysisError = "분석이 취소되었습니다."
            } catch {
                self.analysisError = Task.isCancelled ? "분석이 취소되었습니다." : error.localizedDescription
            }
            self.isAnalyzing = false
        }
    }

    func cancelAnalysis() {
        analysisTask?.cancel()
    }

    func reset() {
        analysisTask?.cancel()
        chatTask?.cancel()
        input = nil
        result = nil
        loadError = nil
        analysisError = nil
        refreshFailed = false
        analysisActivity = []
        isAnalyzing = false
        sessionId = nil
        selectedIssueIds = []
        commentDrafts = [:]
        reviewBodyDraft = nil
        postedIssueIds = []
        postResult = nil
        chat = []
        chatDraft = ""
        isAsking = false
        selection = .overview
        currentRecordId = nil
        reviewedPaths = []
        hiddenFilePaths = []
        fileFilterText = ""
        rebuildIndex()
    }

    // MARK: - History

    /// Reopens a saved review exactly where it was left.
    func open(_ record: HistoryRecord) {
        reset()
        input = record.makeInput()
        currentRecordId = record.id
        result = record.result
        sessionId = record.sessionId
        postedIssueIds = Set(record.postedIssueIds)
        commentDrafts = record.commentDrafts
        chat = record.chat.map { ChatMessage(role: $0.role == "user" ? .user : .assistant, text: $0.text, isError: $0.isError) }
        reviewedPaths = Set(record.reviewedPaths)
        rebuildIndex()
    }


    private var saveWork: DispatchWorkItem?

    private func scheduleSave() {
        guard currentRecordId != nil else { return }
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    func saveNow() {
        guard let id = currentRecordId, let input else { return }
        var record = HistoryCenter.shared.record(id) ?? HistoryRecord(id: id, input: input)
        record.updatedAt = Date()
        record.result = result
        record.sessionId = sessionId
        record.reviewedPaths = Array(reviewedPaths).sorted()
        record.postedIssueIds = Array(postedIssueIds).sorted()
        record.commentDrafts = commentDrafts
        record.chat = chat.filter { !$0.text.isEmpty }.map {
            HistoryRecord.Chat(role: $0.role == .user ? "user" : "assistant", text: $0.text, isError: $0.isError)
        }
        HistoryCenter.shared.upsert(record)
    }

    // MARK: - File list

    var filterError: String? {
        guard fileFilterIsRegex, !fileFilterText.isEmpty else { return nil }
        do { _ = try NSRegularExpression(pattern: fileFilterText); return nil }
        catch { return "정규식 오류" }
    }

    var isFiltering: Bool { !fileFilterText.isEmpty || !hiddenFilePaths.isEmpty }

    func matchesFilter(_ f: DiffFile) -> Bool {
        if hiddenFilePaths.contains(f.path) { return false }
        let q = fileFilterText
        guard !q.isEmpty else { return true }
        if fileFilterIsRegex {
            guard let re = try? NSRegularExpression(pattern: q, options: [.caseInsensitive]) else { return true }
            return re.firstMatch(in: f.path, range: NSRange(f.path.startIndex..., in: f.path)) != nil
        }
        // Plain text: every space-separated word must appear in the path.
        return q.split(separator: " ").allSatisfy { f.path.localizedCaseInsensitiveContains($0) }
    }

    var visibleFiles: [DiffFile] { (input?.files ?? []).filter(matchesFilter) }

    func isReviewed(_ f: DiffFile) -> Bool { reviewedPaths.contains(f.path) }

    func setReviewed(_ f: DiffFile, _ on: Bool) {
        if on { reviewedPaths.insert(f.path) } else { reviewedPaths.remove(f.path) }
    }

    /// Marks the file reviewed and moves to the next unreviewed visible file.
    func markReviewedAndNext(_ f: DiffFile) {
        setReviewed(f, true)
        let files = visibleFiles
        let start = files.firstIndex(where: { $0.id == f.id }) ?? -1
        let next = files.dropFirst(start + 1).first(where: { !isReviewed($0) })
            ?? files.first(where: { !isReviewed($0) })
        selection = next.map { .file($0.id) } ?? .overview
    }

    // MARK: - PR comments

    var prURL: String? {
        if case .pullRequest(let url, _)? = input?.source { return url }
        return nil
    }

    func commentBody(for issue: ReviewIssue) -> String {
        commentDrafts[issue.id] ?? PRCommenter.defaultBody(for: issue)
    }

    func isInline(_ item: AnchoredIssue) -> Bool {
        guard let files = input?.files else { return false }
        return PRCommenter.inlinePosition(item.anchor, files: files) != nil
    }

    var selectedItems: [AnchoredIssue] { anchoredIssues.filter { selectedIssueIds.contains($0.id) } }

    /// Posts the selected issues as one review with the given main comment and review type.
    func postReview(body: String, event: ReviewEvent) {
        guard let prURL, let input, !isPosting else { return }
        let selected = selectedItems
        let items = selected.map { PRCommenter.Item(issue: $0.issue, anchor: $0.anchor, body: commentBody(for: $0.issue)) }
        let ids = Set(selected.map(\.id))
        isPosting = true
        postResult = nil
        Task {
            do {
                let prepared = try await PRCommenter.prepare(prURL: prURL, items: items, files: input.files,
                                                             commitId: input.headSha, body: body, event: event)
                let url = try await PRCommenter.post(prURL: prURL, payload: prepared.payload)
                postedIssueIds.formUnion(ids)
                selectedIssueIds.subtract(ids)
                postResult = .success(url: url, count: ids.count, event: event, moved: prepared.movedToBody)
                reviewBodyDraft = nil
                saveNow()
            } catch {
                postResult = .failure(error.localizedDescription)
            }
            isPosting = false
        }
    }

    func selectedCommentsMarkdown() -> String {
        selectedItems.map { item in
            let loc = item.issue.file + (item.issue.line.map { ":\($0)" } ?? "")
            return "`\(loc)`\n\n\(commentBody(for: item.issue))"
        }.joined(separator: "\n\n---\n\n")
    }

    // MARK: - Chat

    func ask(_ question: String) {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, let input, !isAsking else { return }
        chat.append(ChatMessage(role: .user, text: q))
        chat.append(ChatMessage(role: .assistant, text: ""))
        let replyId = chat.last!.id
        chatDraft = ""
        isAsking = true

        var prompt = q
        if let where_ = currentLocationDescription() {
            prompt = "(리뷰어가 현재 보고 있는 위치: \(where_))\n\n" + q
        }
        if sessionId == nil {
            // No analysis session yet: give the diff as context.
            let (diff, _) = DiffParser.annotatedText(input.files, maxChars: 200_000)
            prompt = """
            아래 변경사항(\(input.title), base \(input.baseRef) / head \(input.headRef))에 대한 리뷰어의 질문입니다. 한국어로 답하세요.
            \(diff)

            질문: \(prompt)
            """
        }

        let service = self.service
        let sid = sessionId
        let cwd = input.source.repoPath
        // Streamed deltas arrive many times a second. Applying each one to `chat` invalidates every
        // view observing the store and re-lays out all earlier answers, which froze the app once a
        // long answer was on screen. Buffer them and apply at most ~10 times a second.
        let buffer = StreamBuffer()
        let flush: () -> Void = { [weak self] in
            let (text, activity) = buffer.take()
            guard let self, !(text.isEmpty && activity.isEmpty),
                  let i = self.chat.firstIndex(where: { $0.id == replyId }) else { return }
            var msg = self.chat[i]
            msg.text += text
            msg.activity += activity
            self.chat[i] = msg
        }
        chatTask = Task {
            do {
                let (text, newSid) = try await service.ask(prompt, sessionId: sid, cwd: cwd) { event in
                    if buffer.add(event) {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { flush() }
                    }
                }
                DispatchQueue.main.async {
                    flush()
                    if let i = self.chat.firstIndex(where: { $0.id == replyId }), !text.isEmpty {
                        self.chat[i].text = text
                    }
                    if !newSid.isEmpty { self.sessionId = newSid }
                    self.isAsking = false
                    self.saveNow()
                }
            } catch {
                let cancelled = Task.isCancelled || error is CancellationError
                DispatchQueue.main.async {
                    flush()
                    if let i = self.chat.firstIndex(where: { $0.id == replyId }) {
                        self.chat[i].text = cancelled ? "취소되었습니다." : error.localizedDescription
                        self.chat[i].isError = true
                    }
                    self.isAsking = false
                }
            }
        }
    }

    func cancelChat() { chatTask?.cancel() }

    /// Prefills the chat box with a reference to a piece of the diff.
    func draftQuestion(about reference: String) {
        showChat = true
        chatDraft = "\(reference)\n"
    }

    private func currentLocationDescription() -> String? {
        guard case .file(let id) = selection, let f = file(id) else { return nil }
        return "파일 \(f.path)"
    }

    // MARK: - Lookups

    func file(_ id: Int) -> DiffFile? { input?.files.first { $0.id == id } }

    var externalIssues: [AnchoredIssue] {
        anchoredIssues.filter { if case .external = $0.anchor { return true } else { return false } }
    }

    func navigate(to item: AnchoredIssue) {
        switch item.anchor {
        case .line(let fid, _, _), .hunk(let fid, _), .file(let fid):
            selection = .file(fid)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self.scrollTarget = "issue-\(item.id)" }
        case .external:
            selection = .overview
        }
    }

    private func rebuildIndex() {
        notesByHunk = [:]; anchoredIssues = []; issuesByLine = [:]
        issuesByHunk = [:]; issuesByFile = [:]; issueCountByFile = [:]
        guard let result, let files = input?.files else { return }
        for n in result.hunkNotes { notesByHunk[n.hunkId] = n }
        for issue in result.issues.sorted(by: { $0.severity < $1.severity }) {
            let anchor = Anchoring.anchor(issue, in: files)
            anchoredIssues.append(AnchoredIssue(issue: issue, anchor: anchor))
            switch anchor {
            case .line(let fid, let hid, let idx):
                issuesByLine[hid, default: [:]][idx, default: []].append(issue)
                issueCountByFile[fid, default: 0] += 1
            case .hunk(let fid, let hid):
                issuesByHunk[hid, default: []].append(issue)
                issueCountByFile[fid, default: 0] += 1
            case .file(let fid):
                issuesByFile[fid, default: []].append(issue)
                issueCountByFile[fid, default: 0] += 1
            case .external:
                break
            }
        }
    }
}
