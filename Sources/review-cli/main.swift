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
    if a == "--analyze" || a == "--comments-dry-run" || a == "--history-roundtrip" || a == "--account" { flags.insert(a) } else if a.hasPrefix("--"), let v = it.next() { opts[a] = v }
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
