import Foundation

/// A saved review: enough to reopen it exactly as it was (diff, analysis, progress, chat).
public struct HistoryRecord: Codable, Identifiable, Hashable {
    public struct Chat: Codable, Hashable {
        public var role: String      // "user" | "assistant"
        public var text: String
        public var isError: Bool
        public init(role: String, text: String, isError: Bool) {
            self.role = role; self.text = text; self.isError = isError
        }
    }

    public var id: UUID
    public var createdAt: Date
    public var updatedAt: Date

    // Source
    public var prURL: String?
    public var repoPath: String?
    public var base: String?
    public var target: String?

    // Loaded diff
    public var title: String
    public var description: String
    public var baseRef: String
    public var headRef: String
    public var headSha: String?
    public var headAvailableLocally: Bool
    public var rawDiff: String

    // Progress
    public var result: ReviewResult?
    public var sessionId: String?
    public var reviewedPaths: [String]
    public var postedIssueIds: [String]
    public var commentDrafts: [String: String]
    public var chat: [Chat]

    public var fileCount: Int
    public var issueCount: Int { result?.issues.count ?? 0 }

    public init(id: UUID = UUID(), input: ReviewInput) {
        self.id = id
        createdAt = Date()
        updatedAt = Date()
        switch input.source {
        case .pullRequest(let url, let repo):
            prURL = url; repoPath = repo
        case .branches(let repo, let b, let t):
            repoPath = repo; base = b; target = t
        }
        title = input.title
        description = input.description
        baseRef = input.baseRef
        headRef = input.headRef
        headSha = input.headSha
        headAvailableLocally = input.headAvailableLocally
        rawDiff = input.rawDiff
        reviewedPaths = []
        postedIssueIds = []
        commentDrafts = [:]
        chat = []
        fileCount = input.files.count
    }

    public var source: ReviewSource {
        if let prURL { return .pullRequest(url: prURL, repoPath: repoPath) }
        return .branches(repoPath: repoPath ?? "", base: base ?? baseRef, target: target ?? headRef)
    }

    public func makeInput() -> ReviewInput {
        ReviewInput(source: source, title: title, description: description, baseRef: baseRef, headRef: headRef,
                    headSha: headSha, headAvailableLocally: headAvailableLocally, rawDiff: rawDiff)
    }
}

/// One JSON file per review under ~/Library/Application Support/ReviewLens/History.
public enum HistoryStorage {
    public static let maxRecords = 100

    public static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("ReviewLens/History", isDirectory: true)
    }

    private static func url(for id: UUID) -> URL { directory.appendingPathComponent("\(id.uuidString).json") }

    private static var encoder: JSONEncoder {
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; return e
    }
    private static var decoder: JSONDecoder {
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d
    }

    public static func save(_ record: HistoryRecord) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try encoder.encode(record).write(to: url(for: record.id), options: .atomic)
    }

    /// Newest first. Old records beyond `maxRecords` are deleted.
    public static func loadAll() -> [HistoryRecord] {
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return [] }
        let records = files.filter { $0.pathExtension == "json" }
            .compactMap { try? decoder.decode(HistoryRecord.self, from: Data(contentsOf: $0)) }
            .sorted { $0.updatedAt > $1.updatedAt }
        for old in records.dropFirst(maxRecords) { delete(old.id) }
        return Array(records.prefix(maxRecords))
    }

    public static func delete(_ id: UUID) {
        try? FileManager.default.removeItem(at: url(for: id))
    }
}
