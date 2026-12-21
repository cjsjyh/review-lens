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

    /// Text of the diff line a comment would attach to; nil if the diff has no such line.
    static func lineText(path: String, line: Int, side: String, in files: [DiffFile]) -> String? {
        for f in files where (side == "LEFT" ? (f.oldPath ?? f.path) : f.path) == path {
            for h in f.hunks {
                for l in h.lines {
                    if side == "LEFT" {
                        if l.kind == .deleted, l.oldLine == line { return l.text }
                    } else if l.kind != .deleted, l.newLine == line {
                        return l.text
                    }
                }
            }
        }
        return nil
    }

    /// GitHub "create review" payload. Issues that can't sit on a diff line go into the review body,
    /// after the main comment (`body`; nil uses `defaultReviewBody`).
    /// `currentFiles` is the PR's diff as it is now, when it changed since `files` was loaded:
    /// a comment stays inline only if the same line with the same text is still in it.
    public static func payload(items: [Item], files: [DiffFile], commitId: String?,
                               body mainBody: String? = nil, event: ReviewEvent = .comment,
                               currentFiles: [DiffFile]? = nil) -> [String: Any] {
        var comments: [[String: Any]] = []
        var general: [String] = []
        for item in items {
            var position = inlinePosition(item.anchor, files: files)
            if let pos = position, let currentFiles,
               lineText(path: pos.path, line: pos.line, side: pos.side, in: currentFiles)
                != lineText(path: pos.path, line: pos.line, side: pos.side, in: files) {
                position = nil
            }
            if let pos = position {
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

    /// A payload ready to post, and how many comments had to move into the review body
    /// because the PR changed after the review was loaded.
    public struct Prepared {
        public let payload: [String: Any]
        public let movedToBody: Int
    }

    /// Builds the payload against the PR as it is now. If the PR head moved since `files` was loaded
    /// (new commits or a force-push), the saved commit may no longer be part of the PR and GitHub
    /// answers 422, so the review is attached to the current head and re-checked against the current diff.
    public static func prepare(prURL: String, items: [Item], files: [DiffFile], commitId: String?,
                               body: String? = nil, event: ReviewEvent = .comment) async throws -> Prepared {
        guard let ref = PRReference.parse(prURL) else { throw PostError.notAPullRequest }
        let head = try await Shell.check("gh", [
            "api", "--hostname", ref.host, "repos/\(ref.owner)/\(ref.repo)/pulls/\(ref.number)", "--jq", ".head.sha",
        ]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !head.isEmpty, head != commitId else {
            return Prepared(payload: payload(items: items, files: files, commitId: commitId, body: body, event: event),
                            movedToBody: 0)
        }
        let env = ref.host == "github.com" ? [:] : ["GH_HOST": ref.host]
        let raw = try await Shell.check("gh", ["pr", "diff", ref.canonicalURL, "--color", "never"], extraEnv: env)
        let before = payload(items: items, files: files, commitId: head, body: body, event: event)
        let after = payload(items: items, files: files, commitId: head, body: body, event: event,
                            currentFiles: DiffParser.parse(raw))
        let count: ([String: Any]) -> Int = { ($0["comments"] as? [Any])?.count ?? 0 }
        return Prepared(payload: after, movedToBody: count(before) - count(after))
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
        let r = try await Shell.run("gh", [
            "api", "--hostname", ref.host, "--method", "POST",
            "repos/\(ref.owner)/\(ref.repo)/pulls/\(ref.number)/reviews", "--input", "-",
        ], input: String(decoding: data, as: UTF8.self))
        guard r.status == 0 else {
            // gh prints only the status line to stderr; GitHub's reason is in the response body on stdout.
            throw ShellError.failed(command: "gh api --hostname \(ref.host)", status: r.status,
                                    stderr: [r.stderr, errorDetail(r.stdout)].joined(separator: "\n"))
        }
        if let obj = try? JSONSerialization.jsonObject(with: Data(r.stdout.utf8)) as? [String: Any],
           let url = obj["html_url"] as? String {
            return url
        }
        return ref.canonicalURL
    }

    /// The `errors` of a GitHub error response, one per line.
    static func errorDetail(_ responseBody: String) -> String {
        guard let obj = try? JSONSerialization.jsonObject(with: Data(responseBody.utf8)) as? [String: Any],
              let errors = obj["errors"] as? [Any] else { return "" }
        return errors.map { e in
            if let s = e as? String { return s }
            if let d = e as? [String: Any], let m = d["message"] as? String { return m }
            return (try? JSONSerialization.data(withJSONObject: e)).map { String(decoding: $0, as: UTF8.self) } ?? "\(e)"
        }.joined(separator: "\n")
    }
}
