import Foundation

/// A repository on GitHub or GitHub Enterprise, as `gh --repo` takes it.
public struct RepoReference: Equatable, Sendable {
    public let host: String
    public let owner: String
    public let repo: String

    /// Accepts `owner/repo`, `host/owner/repo`, or a repository / PR URL.
    public static func parse(_ text: String) -> RepoReference? {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let r = s.range(of: "://") { s = String(s[r.upperBound...]) }
        if s.hasSuffix(".git") { s.removeLast(4) }
        let parts = s.split(separator: "/").map(String.init)
        guard parts.count >= 2 else { return nil }
        let valid = { (p: String) in !p.isEmpty && p.allSatisfy { $0.isLetter || $0.isNumber || "-_.".contains($0) } }
        // A first part with a dot is a host: "github.com/owner/repo/pull/1".
        if parts[0].contains("."), parts.count >= 3 {
            guard valid(parts[1]), valid(parts[2]) else { return nil }
            return RepoReference(host: parts[0], owner: parts[1], repo: parts[2])
        }
        guard parts.count == 2, valid(parts[0]), valid(parts[1]) else { return nil }
        return RepoReference(host: "github.com", owner: parts[0], repo: parts[1])
    }

    public var ghRepoArg: String { host == "github.com" ? "\(owner)/\(repo)" : "\(host)/\(owner)/\(repo)" }
}

/// Where a PR stands with its reviewers.
public enum PRApproval: String, CaseIterable, Sendable {
    case approved, changesRequested, pending

    public var label: String {
        switch self { case .approved: return "승인됨"; case .changesRequested: return "변경 요청"; case .pending: return "승인 전" }
    }
}

public struct PRSummary: Identifiable, Hashable, Sendable, Decodable {
    public struct Author: Hashable, Sendable, Decodable { public let login: String }
    public struct Review: Hashable, Sendable, Decodable {
        public let author: Author?
        public let state: String
    }
    public let number: Int
    public let title: String
    public let url: String
    public let author: Author?
    public let headRefName: String
    public let isDraft: Bool
    public let updatedAt: Date
    public let assignees: [Author]?
    public let reviewDecision: String?
    public let latestReviews: [Review]?
    public var id: String { url }

    public var assigneeLogins: [String] { (assignees ?? []).map(\.login) }

    /// GitHub's own decision when the branch requires reviews; otherwise worked out from each
    /// reviewer's latest review, since GitHub leaves the decision empty there.
    public var approval: PRApproval {
        switch reviewDecision {
        case "APPROVED": return .approved
        case "CHANGES_REQUESTED": return .changesRequested
        case "REVIEW_REQUIRED": return .pending
        default:
            let states = Set((latestReviews ?? []).map(\.state))
            if states.contains("CHANGES_REQUESTED") { return .changesRequested }
            return states.contains("APPROVED") ? .approved : .pending
        }
    }
}

public enum PRList {
    /// The `limit` most recently created open PRs. `gh pr list` has no offset, so "load more"
    /// asks again with a larger limit.
    public static func open(_ repo: RepoReference, limit: Int) async throws -> [PRSummary] {
        let env = repo.host == "github.com" ? [:] : ["GH_HOST": repo.host]
        let json = try await Shell.check("gh", [
            "pr", "list", "--repo", repo.ghRepoArg, "--state", "open", "--limit", String(limit),
            "--json", "number,title,url,author,headRefName,isDraft,updatedAt,assignees,reviewDecision,latestReviews",
        ], extraEnv: env)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode([PRSummary].self, from: Data(json.utf8))
    }
}
