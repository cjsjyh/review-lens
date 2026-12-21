import Foundation
import ReviewCore

signal(SIGPIPE, SIG_IGN)

// Headless check of the pipeline:
//   review-cli --pr <url> [--repo <path>] [--analyze] [--model <m>]
//   review-cli --repo <path> --base <b> --target <t> [--analyze] [--model <m>]

var opts: [String: String] = [:]
var flags: Set<String> = []
var it = CommandLine.arguments.dropFirst().makeIterator()
while let a = it.next() {
    if a == "--analyze" || a == "--comments-dry-run" || a == "--history-roundtrip" || a == "--account" || a == "--payload-demo" { flags.insert(a) } else if a.hasPrefix("--"), let v = it.next() { opts[a] = v }
}

if CommandLine.arguments.contains("--payload-demo") {
    // Builds a review payload from a tiny synthetic diff, for checking --event / --body handling.
    let diff = "diff --git a/a.kt b/a.kt\n--- a/a.kt\n+++ b/a.kt\n@@ -1,2 +1,3 @@\n fun a() {\n+    call()\n }\n"
    let files = DiffParser.parse(diff)
    let json = #"[{"severity":"high","title":"inline","file":"a.kt","line":2,"description":"d"},{"severity":"low","title":"outside","file":"b.kt","line":9,"description":"e"}]"#
    let issues = try! JSONDecoder().decode([ReviewIssue].self, from: Data(json.utf8))
    let items = issues.map { PRCommenter.Item(issue: $0, anchor: Anchoring.anchor($0, in: files), body: "BODY:\($0.title)") }
    let event = opts["--event"].flatMap(ReviewEvent.init(rawValue:)) ?? .comment
    let p = PRCommenter.payload(items: items, files: files, commitId: "abc", body: opts["--body"], event: event)
    let data = try! JSONSerialization.data(withJSONObject: p, options: [.prettyPrinted, .sortedKeys])
    print(String(decoding: data, as: UTF8.self))
    exit(0)
}

if let id = opts["--history-payload"] {
    // Builds the review payload for a saved review against the PR as it is now, without posting it.
    guard let rec = HistoryStorage.loadAll().first(where: { $0.id.uuidString == id }), let url = rec.prURL else {
        print("no such PR review in history"); exit(1)
    }
    let input = rec.makeInput()
    let items = (rec.result?.issues ?? []).map {
        PRCommenter.Item(issue: $0, anchor: Anchoring.anchor($0, in: input.files), body: "BODY:\($0.title)")
    }
    do {
        let p = try await PRCommenter.prepare(prURL: url, items: items, files: input.files, commitId: input.headSha)
        let data = try JSONSerialization.data(withJSONObject: p.payload, options: [.prettyPrinted, .sortedKeys])
        print("saved head: \(input.headSha ?? "-")  moved to body: \(p.movedToBody)\n" + String(decoding: data, as: UTF8.self))
        exit(0)
    } catch {
        print("error: \(error.localizedDescription)"); exit(1)
    }
}

if let path = opts["--markdown"] {
    // Prints how a Markdown answer is split into blocks, for checking the chat renderer.
    let text = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
    for b in Markdown.blocks(text) {
        switch b {
        case .paragraph(let s): print("P: \(Markdown.inline(s).replacingOccurrences(of: "\n", with: "⏎"))")
        case .heading(let l, let s): print("H\(l): \(s)")
        case .code(let lang, let s): print("CODE[\(lang)]: \(s.replacingOccurrences(of: "\n", with: "⏎"))")
        case .rule: print("RULE")
        case .table(let h, let a, let rows): print("TABLE \(h) \(a)"); rows.forEach { print("  \($0)") }
        }
    }
    exit(0)
}

if let path = opts["--highlight"] {
    // Prints each line of a file with its syntax tokens, for checking the highlighter.
    guard let lang = SyntaxLanguage.forPath(path) else { print("no language for \(path)"); exit(1) }
    let text = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
    let lines = text.components(separatedBy: "\n")
    for (n, (line, toks)) in zip(lines, SyntaxHighlighter.highlight(lines: lines, language: lang)).enumerated() {
        let ns = line as NSString
        let desc = toks.map { "\($0.kind.rawValue):\(ns.substring(with: NSRange(location: $0.start, length: $0.length)))" }
        print("\(n + 1)\t\(desc.joined(separator: " | "))")
    }
    exit(0)
}

let source: ReviewSource
if let pr = opts["--pr"] {
    source = .pullRequest(url: pr, repoPath: opts["--repo"])
} else if let repo = opts["--repo"], let base = opts["--base"], let target = opts["--target"] {
    source = .branches(repoPath: repo, base: base, target: target)
} else if CommandLine.arguments.contains("--account") {
    // Shows which account the claude CLI is signed in with.
    do {
        let a = try await ClaudeAccount.load()
        print("loggedIn=\(a.loggedIn) plan=\(a.planLabel ?? "-") org=\(a.orgName ?? "-") method=\(a.authMethod ?? "-") provider=\(a.providerLabel ?? "Anthropic") emailPresent=\(a.email != nil) expires=\(a.expiresAt.map { "\($0)" } ?? "-")")
        exit(0)
    } catch {
        print("error: \(error.localizedDescription)"); exit(1)
    }
} else {
    print("usage: review-cli --pr <url> [--repo <path>] | --repo <path> --base <b> --target <t>  [--analyze] [--model m]")
    exit(2)
}

do {
    let input = try await DiffLoader.load(source)
    print("Title: \(input.title)  (\(input.baseRef) <- \(input.headRef))  head=\(input.headSha ?? "-") local=\(input.headAvailableLocally)")
    for f in input.files {
        print(String(format: "  [%@] %@  +%d -%d  hunks:%d%@", f.status.rawValue, f.path, f.additions, f.deletions, f.hunks.count, f.isGenerated ? " (generated)" : ""))
    }
    if flags.contains("--history-roundtrip") {
        // Encodes a history record, decodes it, rebuilds the input and compares.
        var rec = HistoryRecord(input: input)
        rec.reviewedPaths = [input.files[0].path]
        rec.chat = [.init(role: "user", text: "질문", isError: false)]
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        let back = try dec.decode(HistoryRecord.self, from: try enc.encode(rec))
        let again = back.makeInput()
        let same = again.files.map { $0.hunks.map(\.id) } == input.files.map { $0.hunks.map(\.id) }
            && again.files.map(\.path) == input.files.map(\.path) && back.source == input.source
            && back.reviewedPaths == rec.reviewedPaths && back.chat == rec.chat
        print("history roundtrip: \(same ? "OK" : "MISMATCH")  (\(again.files.count) files)")
        try HistoryStorage.save(rec)
        let found = HistoryStorage.loadAll().contains { $0.id == rec.id }
        HistoryStorage.delete(rec.id)
        print("history disk save/load: \(found ? "OK" : "FAILED")  dir=\(HistoryStorage.directory.path)")
    }
    guard flags.contains("--analyze") else { exit(0) }

    print("\nAnalyzing with Claude...")
    let service = ClaudeService(model: opts["--model"])
    let (result, sid) = try await service.analyze(input) { ev in
        if case .toolUse(let t) = ev { FileHandle.standardError.write(Data("  · \(t)\n".utf8)) }
    }
    print("session: \(sid)\n")
    print("== 개요 (\(result.summary.riskLevel.label)) ==\n\(result.summary.overview)\n")
    for k in result.summary.keyChanges { print(" - \(k)") }

    let allHunks = Set(input.files.flatMap { $0.hunks.map(\.id) })
    let noted = Set(result.hunkNotes.map(\.hunkId))
    print("\nhunk notes: \(result.hunkNotes.count) (diff hunks: \(allHunks.count), matched: \(noted.intersection(allHunks).count))")
    print("\n== 이슈 \(result.issues.count)건 ==")
    for i in result.issues {
        print("[\(i.severity.label)] \(i.title) — \(i.file):\(i.line.map(String.init) ?? "-") → \(Anchoring.anchor(i, in: input.files))")
    }
    if flags.contains("--comments-dry-run") {
        // Builds the PR review payload without posting it.
        let items = result.issues.map { PRCommenter.Item(issue: $0, anchor: Anchoring.anchor($0, in: input.files), body: PRCommenter.defaultBody(for: $0)) }
        let payload = PRCommenter.payload(items: items, files: input.files, commitId: input.headSha)
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
        print("\n== PR review payload (dry run, not posted) ==\n" + String(decoding: data, as: UTF8.self))
    }
} catch {
    FileHandle.standardError.write(Data("error: \(error.localizedDescription)\n".utf8))
    exit(1)
}
