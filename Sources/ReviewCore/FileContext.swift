import Foundation

/// A run of unchanged lines the diff leaves out: above the first hunk, between two hunks, or below the last.
public struct ContextGap: Identifiable, Hashable {
    public let id: String
    /// Hidden lines, numbered on the new (head) side.
    public let newRange: ClosedRange<Int>
    /// `oldLine = newLine + oldOffset` for every line in the gap.
    public let oldOffset: Int
    public let hasHunkAbove: Bool
    public let hasHunkBelow: Bool

    public var count: Int { newRange.count }
}

/// The head version of a changed file, used to show code around the hunks on demand.
/// Kept apart from `DiffFile` so hunk and line ids (anchors, notes, PR comments) never shift.
public struct FileContext {
    public let lines: [String]
    /// Gap directly above each hunk, by hunk id.
    public let gapAbove: [String: ContextGap]
    /// Gap between the last hunk and the end of the file.
    public let trailing: ContextGap?

    /// Returns nil when `lines` is not the file this diff was made from (e.g. a stale commit).
    public init?(file: DiffFile, lines: [String]) {
        var gapAbove: [String: ContextGap] = [:]
        var newNext = 1, oldNext = 1      // first line not yet covered by a hunk
        for (i, h) in file.hunks.enumerated() {
            for l in h.lines where l.kind == .context || l.kind == .added {
                guard let n = l.newLine, n >= 1, n <= lines.count, lines[n - 1] == l.text else { return nil }
            }
            let newCount = h.lines.filter { $0.kind == .context || $0.kind == .added }.count
            let oldCount = h.lines.filter { $0.kind == .context || $0.kind == .deleted }.count
            // With no lines on a side, the header's start is the line *before* the change.
            let newFirst = newCount > 0 ? h.newStart : h.newStart + 1
            let oldFirst = oldCount > 0 ? h.oldStart : h.oldStart + 1
            if newFirst > newNext {
                gapAbove[h.id] = ContextGap(id: "G\(file.id).\(i)", newRange: newNext...(newFirst - 1),
                                            oldOffset: oldFirst - newFirst, hasHunkAbove: i > 0, hasHunkBelow: true)
            }
            newNext = newFirst + newCount
            oldNext = oldFirst + oldCount
        }
        self.lines = lines
        self.gapAbove = gapAbove
        self.trailing = newNext <= lines.count && !file.hunks.isEmpty
            ? ContextGap(id: "G\(file.id).\(file.hunks.count)", newRange: newNext...lines.count,
                         oldOffset: oldNext - newNext, hasHunkAbove: true, hasHunkBelow: false)
            : nil
    }

    /// Line `newLine` of the file as an unchanged diff line.
    public func line(_ newLine: Int, in gap: ContextGap) -> DiffLine {
        DiffLine(id: newLine, kind: .context, text: lines[newLine - 1], oldLine: newLine + gap.oldOffset, newLine: newLine)
    }
}

public enum FileContentLoader {
    /// Whether the diff can leave out part of the file at all.
    public static func canExpand(_ file: DiffFile) -> Bool {
        !file.isBinary && !file.hunks.isEmpty && file.newPath != nil && file.status != .added && file.status != .deleted
    }

    /// Lines of `file` at the head commit: from the local repository when it has the commit, else from GitHub.
    /// Read-only, and never the working tree (it may be on another branch).
    public static func headLines(of file: DiffFile, input: ReviewInput) async -> [String]? {
        guard canExpand(file), let path = file.newPath, let sha = input.headSha else { return nil }
        var text: String?
        if input.headAvailableLocally, let repo = input.source.repoPath {
            text = try? await Shell.check("git", ["-C", repo, "show", "\(sha):\(path)"])
        }
        if text == nil, case .pullRequest(let url, _) = input.source, let ref = PRReference.parse(url),
           let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) {
            text = try? await Shell.check("gh", [
                "api", "--hostname", ref.host, "-H", "Accept: application/vnd.github.raw",
                "repos/\(ref.owner)/\(ref.repo)/contents/\(encoded)?ref=\(sha)",
            ])
        }
        guard let text else { return nil }
        return splitLines(text)
    }

    /// Splits like the diff parser does: on "\n", without the final newline or trailing "\r".
    public static func splitLines(_ text: String) -> [String] {
        var lines = text.components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }
        return lines.map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }
    }
}
