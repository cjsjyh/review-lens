import Foundation

public enum Severity: String, Codable, CaseIterable, Comparable {
    case high, medium, low

    public var label: String {
        switch self { case .high: return "높음"; case .medium: return "중간"; case .low: return "낮음" }
    }
    private var rank: Int { switch self { case .high: return 0; case .medium: return 1; case .low: return 2 } }
    public static func < (a: Severity, b: Severity) -> Bool { a.rank < b.rank }
}

public struct ReviewSummary: Codable, Hashable {
    public var overview: String
    public var keyChanges: [String]
    public var riskLevel: Severity
    public var reviewFocus: [String]?
}

public struct HunkNote: Codable, Hashable {
    public var hunkId: String
    public var title: String
    public var explanation: String
}

public struct ReviewIssue: Codable, Hashable, Identifiable {
    public var id: String { "\(file):\(line ?? 0):\(title)" }
    public var severity: Severity
    public var category: String?
    public var title: String
    public var file: String
    public var line: Int?
    public var hunkId: String?
    public var description: String
    public var impact: String?
    public var suggestion: String?
}

public struct ReviewResult: Codable, Hashable {
    public var summary: ReviewSummary
    public var hunkNotes: [HunkNote]
    public var issues: [ReviewIssue]
}

/// Where an issue sits relative to the parsed diff.
public enum IssueAnchor: Hashable {
    case line(fileId: Int, hunkId: String, lineIndex: Int)
    case hunk(fileId: Int, hunkId: String)
    case file(fileId: Int)
    /// Points to code outside the diff (e.g. an affected caller).
    case external(path: String, line: Int?)
}

public enum Anchoring {
    public static func findFile(_ path: String, in files: [DiffFile]) -> DiffFile? {
        let p = path.hasPrefix("./") ? String(path.dropFirst(2)) : path
        if let f = files.first(where: { $0.path == p || $0.oldPath == p }) { return f }
        // Tolerate absolute paths or extra prefixes returned by Claude.
        return files.first(where: { p.hasSuffix("/" + $0.path) || $0.path.hasSuffix("/" + p) })
    }

    /// Validates Claude's location against the parsed diff, falling back gracefully.
    public static func anchor(_ issue: ReviewIssue, in files: [DiffFile]) -> IssueAnchor {
        guard let file = findFile(issue.file, in: files) else {
            return .external(path: issue.file, line: issue.line)
        }
        if let line = issue.line {
            // Prefer the hunk Claude named, then any hunk containing the line.
            let ordered = file.hunks.sorted { a, _ in a.id == issue.hunkId }
            for h in ordered {
                if let l = h.lines.first(where: { $0.newLine == line && $0.kind != .deleted }) {
                    return .line(fileId: file.id, hunkId: h.id, lineIndex: l.id)
                }
            }
            for h in ordered {
                if let l = h.lines.first(where: { $0.oldLine == line && $0.kind == .deleted }) {
                    return .line(fileId: file.id, hunkId: h.id, lineIndex: l.id)
                }
            }
        }
        if let hid = issue.hunkId, file.hunks.contains(where: { $0.id == hid }) {
            return .hunk(fileId: file.id, hunkId: hid)
        }
        if let line = issue.line {
            // Line exists in the file but outside the changed hunks.
            return .external(path: file.path, line: line)
        }
        return .file(fileId: file.id)
    }
}
