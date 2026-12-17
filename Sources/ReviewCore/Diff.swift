import Foundation

public enum FileStatus: String, Codable {
    case added, deleted, modified, renamed
}

public enum LineKind: String, Codable {
    case context, added, deleted, meta
}

public struct DiffLine: Identifiable, Hashable {
    public let id: Int          // index within the hunk
    public let kind: LineKind
    public let text: String
    public let oldLine: Int?
    public let newLine: Int?
}

public struct Hunk: Identifiable, Hashable {
    public let id: String       // "H<file>.<hunk>", e.g. "H3.2" (1-based)
    public let header: String
    public let oldStart: Int
    public let newStart: Int
    public var lines: [DiffLine]

    public var newRange: ClosedRange<Int>? {
        let nums = lines.compactMap(\.newLine)
        guard let lo = nums.min(), let hi = nums.max() else { return nil }
        return lo...hi
    }
}

public struct DiffFile: Identifiable, Hashable {
    public let id: Int          // 1-based
    public var oldPath: String?
    public var newPath: String?
    public var status: FileStatus
    public var isBinary: Bool
    public var hunks: [Hunk]

    public var path: String { newPath ?? oldPath ?? "(unknown)" }
    public var additions: Int { hunks.reduce(0) { $0 + $1.lines.filter { $0.kind == .added }.count } }
    public var deletions: Int { hunks.reduce(0) { $0 + $1.lines.filter { $0.kind == .deleted }.count } }

    /// Lock files, minified bundles etc. — shown in the UI but not sent to Claude line by line.
    public var isGenerated: Bool {
        let name = (path as NSString).lastPathComponent.lowercased()
        let generatedNames: Set<String> = [
            "package-lock.json", "yarn.lock", "pnpm-lock.yaml", "gemfile.lock", "podfile.lock",
            "cargo.lock", "poetry.lock", "composer.lock", "go.sum", "package.resolved", "gradle.lockfile",
        ]
        return generatedNames.contains(name) || name.hasSuffix(".min.js") || name.hasSuffix(".min.css")
            || name.hasSuffix(".map") || name.hasSuffix(".snap")
    }
}

public enum DiffParser {
    public static func parse(_ text: String) -> [DiffFile] {
        var files: [DiffFile] = []
        var current: DiffFile?
        var hunk: Hunk?
        var oldLine = 0, newLine = 0
        var oldRemaining = 0, newRemaining = 0

        func flushHunk() {
            if let h = hunk { current?.hunks.append(h) }
            hunk = nil
        }
        func flushFile() {
            flushHunk()
            if let f = current { files.append(f) }
            current = nil
        }

        let headerRegex = try! NSRegularExpression(pattern: #"^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@(.*)$"#)

        for rawLine in text.components(separatedBy: "\n") {
            let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine

            // Inside a hunk: use line counts so "--- foo" deleted lines aren't mistaken for headers.
            if hunk != nil, oldRemaining > 0 || newRemaining > 0 {
                guard var h = hunk else { continue }
                let idx = h.lines.count
                if line.hasPrefix("+") {
                    h.lines.append(DiffLine(id: idx, kind: .added, text: String(line.dropFirst()), oldLine: nil, newLine: newLine))
                    newLine += 1; newRemaining -= 1
                } else if line.hasPrefix("-") {
                    h.lines.append(DiffLine(id: idx, kind: .deleted, text: String(line.dropFirst()), oldLine: oldLine, newLine: nil))
                    oldLine += 1; oldRemaining -= 1
                } else if line.hasPrefix("\\") {
                    h.lines.append(DiffLine(id: idx, kind: .meta, text: line, oldLine: nil, newLine: nil))
                } else {
                    let body = line.hasPrefix(" ") ? String(line.dropFirst()) : line
                    h.lines.append(DiffLine(id: idx, kind: .context, text: body, oldLine: oldLine, newLine: newLine))
                    oldLine += 1; newLine += 1; oldRemaining -= 1; newRemaining -= 1
                }
                hunk = h
                continue
            }

            if line.hasPrefix("\\"), var h = hunk {
                h.lines.append(DiffLine(id: h.lines.count, kind: .meta, text: line, oldLine: nil, newLine: nil))
                hunk = h
                continue
            }

            if line.hasPrefix("diff --git ") {
                flushFile()
                var f = DiffFile(id: files.count + 1, oldPath: nil, newPath: nil, status: .modified, isBinary: false, hunks: [])
                // Fallback paths from "diff --git a/x b/y"
                let rest = String(line.dropFirst("diff --git ".count))
                if let range = rest.range(of: " b/", options: .backwards) {
                    f.oldPath = stripPrefix(String(rest[..<range.lowerBound]))
                    f.newPath = String(rest[range.upperBound...])
                }
                current = f
                continue
            }

            guard current != nil else { continue }

            if line.hasPrefix("new file mode") {
                current?.status = .added
            } else if line.hasPrefix("deleted file mode") {
                current?.status = .deleted
            } else if line.hasPrefix("rename from ") {
                current?.oldPath = String(line.dropFirst("rename from ".count)); current?.status = .renamed
            } else if line.hasPrefix("rename to ") {
                current?.newPath = String(line.dropFirst("rename to ".count)); current?.status = .renamed
            } else if line.hasPrefix("Binary files ") || line.hasPrefix("GIT binary patch") {
                current?.isBinary = true
            } else if line.hasPrefix("--- ") {
                let p = String(line.dropFirst(4))
                if p == "/dev/null" { current?.oldPath = nil; current?.status = .added } else { current?.oldPath = stripPrefix(p) }
            } else if line.hasPrefix("+++ ") {
                let p = String(line.dropFirst(4))
                if p == "/dev/null" { current?.newPath = nil; current?.status = .deleted } else { current?.newPath = stripPrefix(p) }
            } else if line.hasPrefix("@@"),
                      let m = headerRegex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) {
                flushHunk()
                func group(_ i: Int) -> Int? {
                    guard let r = Range(m.range(at: i), in: line) else { return nil }
                    return Int(line[r])
                }
                oldLine = group(1) ?? 0
                oldRemaining = group(2) ?? 1
                newLine = group(3) ?? 0
                newRemaining = group(4) ?? 1
                let fileId = current!.id
                let hunkNo = current!.hunks.count + 1
                hunk = Hunk(id: "H\(fileId).\(hunkNo)", header: line, oldStart: oldLine, newStart: newLine, lines: [])
            }
        }
        flushFile()
        return files
    }

    private static func stripPrefix(_ p: String) -> String {
        var s = p
        if s.hasPrefix("\"") && s.hasSuffix("\"") && s.count >= 2 { s = String(s.dropFirst().dropLast()) }
        if s.hasPrefix("a/") || s.hasPrefix("b/") { s = String(s.dropFirst(2)) }
        return s
    }

    /// Renders the diff for the prompt with hunk ids and explicit line numbers so Claude can anchor notes.
    public static func annotatedText(_ files: [DiffFile], maxChars: Int = 350_000) -> (text: String, truncated: Bool) {
        var out = ""
        var truncated = false
        for f in files {
            var header = "\n=== FILE \(f.id): \(f.path) [\(f.status.rawValue)]"
            if f.status == .renamed, let old = f.oldPath { header += " (from \(old))" }
            out += header + "\n"
            if f.isBinary { out += "(binary file — omitted)\n"; continue }
            if f.isGenerated { out += "(generated/lock file, +\(f.additions) -\(f.deletions) — content omitted)\n"; continue }
            for h in f.hunks {
                out += "--- HUNK \(h.id) \(h.header)\n"
                for l in h.lines {
                    switch l.kind {
                    case .added:   out += "n\(l.newLine!)\t+ \(l.text)\n"
                    case .deleted: out += "o\(l.oldLine!)\t- \(l.text)\n"
                    case .context: out += "n\(l.newLine!)\t  \(l.text)\n"
                    case .meta:    out += "\t\(l.text)\n"
                    }
                }
                if out.utf8.count > maxChars { truncated = true; break }
            }
            if truncated { out += "\n(... diff truncated: too large ...)\n"; break }
        }
        return (out, truncated)
    }
}
