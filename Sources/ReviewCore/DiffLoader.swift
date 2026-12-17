import Foundation

public enum ReviewSource: Equatable {
    /// PR URL (GitHub or GitHub Enterprise). `repoPath` is optional; with it Claude can read surrounding code.
    case pullRequest(url: String, repoPath: String?)
    /// Local repository, `git diff base...target`.
    case branches(repoPath: String, base: String, target: String)

    public var repoPath: String? {
        switch self {
        case .pullRequest(_, let p): return p
        case .branches(let p, _, _): return p
        }
    }
}

public struct ReviewInput {
    public let source: ReviewSource
    public let title: String
    public let description: String
    public let baseRef: String
    public let headRef: String
    /// Commit SHA of the head (PR head commit, or resolved target branch).
    public let headSha: String?
    /// Whether `headSha` exists in the local repository (so Claude can `git show` it).
    public let headAvailableLocally: Bool
    public let rawDiff: String
    public let files: [DiffFile]

    public init(source: ReviewSource, title: String, description: String, baseRef: String, headRef: String,
                headSha: String?, headAvailableLocally: Bool, rawDiff: String, files: [DiffFile]? = nil) {
        self.source = source; self.title = title; self.description = description
        self.baseRef = baseRef; self.headRef = headRef; self.headSha = headSha
        self.headAvailableLocally = headAvailableLocally; self.rawDiff = rawDiff
        self.files = files ?? DiffParser.parse(rawDiff)
    }
}

public struct PRReference: Equatable {
    public let host: String
    public let owner: String
    public let repo: String
    public let number: Int

    public static func parse(_ url: String) -> PRReference? {
        let pattern = #"^https?://([^/]+)/([^/]+)/([^/]+)/pull/(\d+)"#
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: url, range: NSRange(url.startIndex..., in: url)) else { return nil }
        func g(_ i: Int) -> String { String(url[Range(m.range(at: i), in: url)!]) }
        return PRReference(host: g(1), owner: g(2), repo: g(3), number: Int(g(4)) ?? 0)
    }

    public var canonicalURL: String { "https://\(host)/\(owner)/\(repo)/pull/\(number)" }
}

public enum DiffLoaderError: LocalizedError {
    case invalidPRURL(String)
    case notARepository(String)
    case emptyDiff

    public var errorDescription: String? {
        switch self {
        case .invalidPRURL(let u): return "PR 주소 형식이 올바르지 않습니다: \(u)\n예) https://github.com/owner/repo/pull/123"
        case .notARepository(let p): return "git 저장소가 아닙니다: \(p)"
        case .emptyDiff: return "변경사항이 없습니다."
        }
    }
}

public enum DiffLoader {
    public static func load(_ source: ReviewSource) async throws -> ReviewInput {
        switch source {
        case .pullRequest(let url, let repoPath):
            return try await loadPR(url: url, repoPath: repoPath, source: source)
        case .branches(let repoPath, let base, let target):
            return try await loadBranches(repoPath: repoPath, base: base, target: target, source: source)
        }
    }

    private struct PRView: Decodable {
        let title: String
        let body: String?
        let baseRefName: String
        let headRefName: String
        let headRefOid: String?
    }

    private static func loadPR(url: String, repoPath: String?, source: ReviewSource) async throws -> ReviewInput {
        guard let ref = PRReference.parse(url.trimmingCharacters(in: .whitespaces)) else {
            throw DiffLoaderError.invalidPRURL(url)
        }
        let env = ref.host == "github.com" ? [:] : ["GH_HOST": ref.host]
        let prURL = ref.canonicalURL

        async let viewJSON = Shell.check("gh", ["pr", "view", prURL, "--json", "title,body,baseRefName,headRefName,headRefOid"], extraEnv: env)
        async let diffText = Shell.check("gh", ["pr", "diff", prURL, "--color", "never"], extraEnv: env)

        let view = try JSONDecoder().decode(PRView.self, from: Data(try await viewJSON.utf8))
        let raw = try await diffText
        let files = DiffParser.parse(raw)
        guard !files.isEmpty else { throw DiffLoaderError.emptyDiff }

        var available = false
        if let repoPath, let sha = view.headRefOid {
            available = (try? await Shell.run("git", ["-C", repoPath, "cat-file", "-e", "\(sha)^{commit}"]))?.status == 0
        }

        return ReviewInput(
            source: source,
            title: "#\(ref.number) \(view.title)",
            description: view.body ?? "",
            baseRef: view.baseRefName,
            headRef: view.headRefName,
            headSha: view.headRefOid,
            headAvailableLocally: available,
            rawDiff: raw,
            files: files
        )
    }

    private static func loadBranches(repoPath: String, base: String, target: String, source: ReviewSource) async throws -> ReviewInput {
        let r = try await Shell.run("git", ["-C", repoPath, "rev-parse", "--git-dir"])
        guard r.status == 0 else { throw DiffLoaderError.notARepository(repoPath) }

        // Read-only commands only: never checkout or modify the user's repository.
        let raw = try await Shell.check("git", [
            "-C", repoPath, "-c", "core.quotepath=false",
            "diff", "--no-color", "--no-ext-diff", "-M", "\(base)...\(target)",
        ])
        let files = DiffParser.parse(raw)
        guard !files.isEmpty else { throw DiffLoaderError.emptyDiff }

        let log = (try? await Shell.check("git", [
            "-C", repoPath, "log", "--no-color", "--format=- %s", "\(base)..\(target)",
        ])) ?? ""

        let sha = (try? await Shell.check("git", ["-C", repoPath, "rev-parse", "--verify", "\(target)^{commit}"]))?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return ReviewInput(
            source: source,
            title: "\(base) ← \(target)",
            description: log.isEmpty ? "" : "커밋 목록:\n\(log)",
            baseRef: base,
            headRef: target,
            headSha: sha,
            headAvailableLocally: sha != nil,
            rawDiff: raw,
            files: files
        )
    }

    /// Local branches, for the picker.
    public static func branches(repoPath: String) async -> [String] {
        guard let out = try? await Shell.check("git", [
            "-C", repoPath, "for-each-ref", "--format=%(refname:short)", "refs/heads", "refs/remotes",
        ]) else { return [] }
        return out.split(separator: "\n").map(String.init).filter { !$0.hasSuffix("/HEAD") }
    }
}
