import Foundation

/// GitHub review type.
public enum ReviewEvent: String, CaseIterable, Sendable {
    case comment = "COMMENT"
    case approve = "APPROVE"
    case requestChanges = "REQUEST_CHANGES"

    public var label: String {
        switch self {
        case .comment: return "코멘트"
        case .approve: return "승인 (Approve)"
        case .requestChanges: return "변경 요청 (Request changes)"
        }
    }
}

/// Posts selected issues to a PR as one review with inline comments.
public enum PRCommenter {
    public struct Item {
        public let issue: ReviewIssue
        public let anchor: IssueAnchor
        public let body: String
        public init(issue: ReviewIssue, anchor: IssueAnchor, body: String) {
            self.issue = issue; self.anchor = anchor; self.body = body
        }
    }

    public enum PostError: LocalizedError {
        case notAPullRequest
        case nothingSelected
        case bodyRequired
        public var errorDescription: String? {
            switch self {
            case .notAPullRequest: return "PR 주소로 시작한 리뷰에서만 코멘트를 등록할 수 있습니다."
            case .nothingSelected: return "등록할 문제사항을 선택하세요."
            case .bodyRequired: return "메인 코멘트를 입력하거나 코멘트를 하나 이상 선택하세요."
            }
        }
    }

    /// Default comment text for an issue.
    public static func defaultBody(for issue: ReviewIssue) -> String {
        var s = "**[\(issue.severity.label)] \(issue.title)**\n\n\(issue.description)"
        if let impact = issue.impact, !impact.isEmpty { s += "\n\n**영향**: \(impact)" }
        if let sug = issue.suggestion, !sug.isEmpty { s += "\n\n**제안**: \(sug)" }
        return s
    }

    /// Where on the diff GitHub should attach the comment; nil = not attachable inline.
    public static func inlinePosition(_ anchor: IssueAnchor, files: [DiffFile]) -> (path: String, line: Int, side: String)? {
        switch anchor {
        case .line(let fid, let hid, let idx):
            guard let f = files.first(where: { $0.id == fid }),
                  let h = f.hunks.first(where: { $0.id == hid }),
                  idx < h.lines.count else { return nil }
            let l = h.lines[idx]
            if l.kind == .deleted, let old = l.oldLine { return (f.oldPath ?? f.path, old, "LEFT") }
            if let new = l.newLine { return (f.path, new, "RIGHT") }
            return nil
        case .hunk(let fid, let hid):
            guard let f = files.first(where: { $0.id == fid }),
                  let h = f.hunks.first(where: { $0.id == hid }) else { return nil }
            if let last = h.lines.last(where: { $0.newLine != nil && $0.kind != .deleted }), let n = last.newLine {
                return (f.path, n, "RIGHT")
            }
            if let last = h.lines.last(where: { $0.kind == .deleted }), let o = last.oldLine {
                return (f.oldPath ?? f.path, o, "LEFT")
            }
            return nil
        case .file, .external:
            return nil
        }
    }

    /// Default main comment of the review.
    public static func defaultReviewBody(count: Int) -> String {
        count > 0 ? "🔍 ReviewLens(Claude) 리뷰: 지적사항 \(count)건" : ""
    }

    /// GitHub "create review" payload. Issues that can't sit on a diff line go into the review body,
    /// after the main comment (`body`; nil uses `defaultReviewBody`).
    public static func payload(items: [Item], files: [DiffFile], commitId: String?,
                               body mainBody: String? = nil, event: ReviewEvent = .comment) -> [String: Any] {
        var comments: [[String: Any]] = []
        var general: [String] = []
        for item in items {
            if let pos = inlinePosition(item.anchor, files: files) {
                comments.append(["path": pos.path, "line": pos.line, "side": pos.side, "body": item.body])
            } else {
                let loc = item.issue.file + (item.issue.line.map { ":\($0)" } ?? "")
                general.append("#### `\(loc)`\n\(item.body)")
            }
        }
        var body = (mainBody ?? defaultReviewBody(count: items.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        if !general.isEmpty {
            body += (body.isEmpty ? "" : "\n\n") + general.joined(separator: "\n\n---\n\n")
        }
        var p: [String: Any] = ["event": event.rawValue, "body": body, "comments": comments]
        if let commitId, !commitId.isEmpty { p["commit_id"] = commitId }
        return p
    }

    /// Posts the review via `gh api`. Returns the review URL.
    public static func post(prURL: String, payload: [String: Any]) async throws -> String {
        guard let ref = PRReference.parse(prURL) else { throw PostError.notAPullRequest }
        // GitHub rejects a COMMENT / REQUEST_CHANGES review with neither body nor comments.
        let body = (payload["body"] as? String) ?? ""
        let comments = (payload["comments"] as? [Any]) ?? []
        if payload["event"] as? String != ReviewEvent.approve.rawValue, body.isEmpty, comments.isEmpty {
            throw PostError.bodyRequired
        }
        let data = try JSONSerialization.data(withJSONObject: payload)
        let out = try await Shell.check("gh", [
            "api", "--hostname", ref.host, "--method", "POST",
            "repos/\(ref.owner)/\(ref.repo)/pulls/\(ref.number)/reviews", "--input", "-",
        ], input: String(decoding: data, as: UTF8.self))
        if let obj = try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any],
           let url = obj["html_url"] as? String {
            return url
        }
        return ref.canonicalURL
    }
}
