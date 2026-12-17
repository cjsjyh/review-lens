import Foundation

public enum ClaudeError: LocalizedError {
    case failed(String)
    case badOutput(String)

    public var errorDescription: String? {
        switch self {
        case .failed(let m): return "Claude 실행 실패: \(m)"
        case .badOutput(let m): return "Claude 응답을 해석하지 못했습니다: \(m)"
        }
    }
}

/// Progress events reported while Claude works.
public enum ClaudeEvent {
    case toolUse(String)       // e.g. "Read Sources/App.swift"
    case textDelta(String)     // streamed answer text
}

public struct ClaudeService {
    public var model: String?          // nil = Claude Code default
    public var guidelines: String?     // nil = defaultGuidelines
    public var executable: String = "claude"

    public init(model: String? = nil, guidelines: String? = nil) { self.model = model; self.guidelines = guidelines }

    public static var isInstalled: Bool { Shell.which("claude") != nil }

    /// Read-only tools: Claude can explore the repository to find impacted code, never modify it.
    static let readOnlyTools = [
        "Read", "Grep", "Glob",
        "Bash(git show:*)", "Bash(git log:*)", "Bash(git grep:*)", "Bash(git diff:*)", "Bash(git blame:*)",
    ]
    static let deniedTools = ["Edit", "Write", "NotebookEdit", "WebFetch", "WebSearch"]

    static let schema: String = """
    {"type":"object","properties":{
      "summary":{"type":"object","properties":{
        "overview":{"type":"string"},
        "keyChanges":{"type":"array","items":{"type":"string"}},
        "riskLevel":{"type":"string","enum":["high","medium","low"]},
        "reviewFocus":{"type":"array","items":{"type":"string"}}
      },"required":["overview","keyChanges","riskLevel"]},
      "hunkNotes":{"type":"array","items":{"type":"object","properties":{
        "hunkId":{"type":"string"},"title":{"type":"string"},"explanation":{"type":"string"}
      },"required":["hunkId","title","explanation"]}},
      "issues":{"type":"array","items":{"type":"object","properties":{
        "severity":{"type":"string","enum":["high","medium","low"]},
        "category":{"type":"string"},
        "title":{"type":"string"},
        "file":{"type":"string"},
        "line":{"type":"integer"},
        "hunkId":{"type":"string"},
        "description":{"type":"string"},
        "impact":{"type":"string"},
        "suggestion":{"type":"string"}
      },"required":["severity","title","file","description"]}}
    },"required":["summary","hunkNotes","issues"]}
    """

    /// Editable part of the review prompt: reviewer role, writing style, what counts as a problem.
    public static let defaultGuidelines = """
    당신은 시니어 코드 리뷰어입니다. 아래 변경사항(PR)을 리뷰어가 빠르게 이해하고 위험을 찾을 수 있도록 분석하세요.
    모든 설명은 한국어로, 간결하고 구체적으로 작성하세요.

    ## 설명 작성 기준
    - 개요(summary.overview): PR 전체가 무엇을, 왜 바꾸는지 3~6문장. 동작 흐름 변화 중심.
    - 핵심 변경(summary.keyChanges): 핵심 변경 항목 목록.
    - 리뷰 포인트(summary.reviewFocus): 리뷰어가 특히 봐야 할 부분.
    - 코드 설명(hunkNotes): title 은 한 줄 요약, explanation 은 이 코드가 어떻게 동작하는지,
      이전과 무엇이 달라지는지 2~5문장.

    ## 문제로 지적할 것 (issues)
    - 버그, 회귀, 호환성 깨짐, 동시성, null/에러 처리, 보안, 성능, 데이터 마이그레이션, 누락된 테스트
    - 변경된 코드를 사용하는 다른 곳(호출부, 구현체, 테스트, 설정)에 생길 수 있는 문제
    - description 은 무엇이 문제인지, impact 는 어떤 상황에서 어디에 어떤 문제가 생기는지, suggestion 은 해결 방안
    - 추측성 사소한 스타일 지적은 제외. 문제가 없으면 빈 배열.
    """

    /// The fixed part (change info, tools, output format, diff) wraps the editable guidelines.
    public static func analysisPrompt(_ input: ReviewInput, hasRepo: Bool, guidelines: String? = nil) -> String {
        let (diffText, truncated) = DiffParser.annotatedText(input.files)
        let headNote: String
        if input.headAvailableLocally, let sha = input.headSha {
            headNote = "작업 트리가 head 가 아닐 수 있으므로, 변경 후 코드가 필요하면 `git show \(sha):<path>` 를 사용하세요."
        } else {
            headNote = "로컬 저장소에 head 커밋이 없을 수 있습니다 (fetch 안 됨). 저장소의 코드는 변경 전 기준일 수 있으니 diff 를 우선하세요."
        }
        let repoNote = hasRepo
            ? """
              현재 작업 디렉터리는 이 저장소입니다. Read/Grep/Glob 및 git show/grep/log 로 변경된 함수·타입·설정을 \
              사용하는 다른 코드(호출부, 구현체, 테스트, 설정)를 찾아 영향 범위를 확인하세요. \
              \(headNote)
              """
            : "로컬 저장소가 없으므로 diff 내용만으로 판단하세요."
        let g = (guidelines?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? defaultGuidelines

        return """
        \(g)

        # 변경 정보
        - 제목: \(input.title)
        - base: \(input.baseRef) / head: \(input.headRef)
        - 설명:
        \(input.description.isEmpty ? "(없음)" : input.description)

        # 조사 방법
        \(repoNote)

        # 출력 형식 (반드시 지킬 것)
        - summary: overview, keyChanges, riskLevel(high/medium/low), reviewFocus.
        - hunkNotes: diff 의 **모든 HUNK** 에 대해 하나씩 작성 (content omitted 파일 제외).
          hunkId 는 diff 에 표시된 "H<파일>.<번호>" 값을 그대로 사용.
        - issues: 각 항목에
          - file: 저장소 루트 기준 경로. 문제가 diff 밖(예: 변경된 함수를 호출하는 다른 파일)에 있으면 그 파일 경로.
          - line: 변경 후 파일 기준 줄 번호 (diff 의 n<숫자>). 삭제된 줄이면 o<숫자> 의 숫자.
          - hunkId: 관련 hunk 가 있으면 지정.
          - severity, title, description, impact, suggestion, category.
        \(truncated ? "\n※ diff 가 너무 커서 일부가 잘렸습니다. 잘린 부분은 필요하면 저장소에서 직접 확인하세요.\n" : "")
        # DIFF
        줄 표기: n<번호> = 변경 후 파일의 줄, o<번호> = 삭제된 (변경 전) 줄.
        \(diffText)
        """
    }

    private func baseArgs() -> [String] {
        var args = ["-p", "--output-format", "stream-json", "--verbose", "--include-partial-messages"]
        // Only read-capable built-in tools; Bash is limited to the git read commands below. No MCP servers.
        args += ["--tools", "Read,Grep,Glob,Bash", "--strict-mcp-config"]
        args += ["--allowedTools"] + Self.readOnlyTools
        args += ["--disallowedTools"] + Self.deniedTools
        if let model, !model.isEmpty { args += ["--model", model] }
        return args
    }

    /// Runs the full analysis. Returns the result and the session id for follow-up questions.
    public func analyze(
        _ input: ReviewInput,
        onEvent: @escaping (ClaudeEvent) -> Void = { _ in }
    ) async throws -> (ReviewResult, String) {
        let repo = input.source.repoPath
        let prompt = Self.analysisPrompt(input, hasRepo: repo != nil, guidelines: guidelines)
        let args = baseArgs() + ["--json-schema", Self.schema]
        let final = try await runStreaming(args: args, prompt: prompt, cwd: repo, onEvent: onEvent)

        let decoder = JSONDecoder()
        if let structured = final.structured,
           let result = try? decoder.decode(ReviewResult.self, from: structured) {
            return (result, final.sessionId)
        }
        // Fallback: the result text itself may be JSON (possibly fenced).
        if let data = Self.extractJSON(final.text).data(using: .utf8),
           let result = try? decoder.decode(ReviewResult.self, from: data) {
            return (result, final.sessionId)
        }
        throw ClaudeError.badOutput(String(final.text.prefix(500)))
    }

    /// Follow-up question in the same session as the analysis, streamed.
    public func ask(
        _ question: String,
        sessionId: String?,
        cwd: String?,
        onEvent: @escaping (ClaudeEvent) -> Void
    ) async throws -> (text: String, sessionId: String) {
        var args = baseArgs()
        if let sessionId { args += ["--resume", sessionId] }
        let final = try await runStreaming(args: args, prompt: question, cwd: cwd, onEvent: onEvent)
        return (final.text, final.sessionId)
    }

    struct FinalResult {
        var text: String
        var structured: Data?
        var sessionId: String
    }

    private func runStreaming(
        args: [String], prompt: String, cwd: String?,
        onEvent: @escaping (ClaudeEvent) -> Void
    ) async throws -> FinalResult {
        let lock = NSLock()
        var final: FinalResult?
        var errorMessage: String?

        // Without a repo, run in an empty temp dir so Claude doesn't wander through an unrelated folder.
        let workDir = cwd ?? {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ReviewLens", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            return dir.path
        }()

        let result = try await Shell.run(executable, args, cwd: workDir, input: prompt) { line in
            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let type = obj["type"] as? String else { return }
            switch type {
            case "stream_event":
                if let ev = obj["event"] as? [String: Any],
                   ev["type"] as? String == "content_block_delta",
                   let delta = ev["delta"] as? [String: Any],
                   delta["type"] as? String == "text_delta",
                   let text = delta["text"] as? String {
                    onEvent(.textDelta(text))
                }
            case "assistant":
                if let msg = obj["message"] as? [String: Any],
                   let content = msg["content"] as? [[String: Any]] {
                    for block in content where block["type"] as? String == "tool_use" {
                        let name = block["name"] as? String ?? "tool"
                        if name == "StructuredOutput" { continue }
                        let input = block["input"] as? [String: Any] ?? [:]
                        let detail = (input["file_path"] ?? input["pattern"] ?? input["command"] ?? input["path"]) as? String ?? ""
                        onEvent(.toolUse("\(name) \(detail)"))
                    }
                }
            case "result":
                let isError = obj["is_error"] as? Bool ?? false
                let text = obj["result"] as? String ?? ""
                let sid = obj["session_id"] as? String ?? ""
                var structured: Data?
                if let s = obj["structured_output"], !(s is NSNull) {
                    structured = try? JSONSerialization.data(withJSONObject: s)
                }
                lock.lock()
                if isError { errorMessage = text.isEmpty ? (obj["subtype"] as? String ?? "error") : text }
                final = FinalResult(text: text, structured: structured, sessionId: sid)
                lock.unlock()
            default:
                break
            }
        }

        let (finalResult, err) = lock.withLock { (final, errorMessage) }
        if let err { throw ClaudeError.failed(err) }
        guard let final = finalResult else {
            let err = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw ClaudeError.failed(err.isEmpty ? "응답 없음 (exit \(result.status))" : err)
        }
        return final
    }

    static func extractJSON(_ text: String) -> String {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}") else { return text }
        return String(text[start...end])
    }
}
