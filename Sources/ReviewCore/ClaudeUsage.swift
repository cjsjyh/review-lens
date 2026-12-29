import Foundation

/// Plan usage limits (the numbers Claude Code's `/usage` shows).
///
/// There is no CLI command for this, so it reads the OAuth token Claude Code keeps in the login
/// keychain and calls the same (undocumented) endpoint Claude Code uses. The token is only read,
/// never refreshed: refreshing would rotate it under Claude Code. May break if the endpoint changes.
public struct ClaudeUsage: Equatable {
    public struct Limit: Equatable, Identifiable {
        public var id: String
        public var label: String
        public var percent: Double
        public var resetsAt: Date?
        /// "normal", "warning", "critical", ... as the server reports it.
        public var severity: String?
    }

    public var limits: [Limit]

    public static func load() async throws -> ClaudeUsage {
        let token = try await accessToken()
        var req = URLRequest(url: URL(string: "https://api.anthropic.com/api/oauth/usage")!, timeoutInterval: 15)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        let (data, response) = try await URLSession.shared.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            if status == 401 { throw UsageError.tokenExpired }
            throw UsageError.http(status)
        }
        return try parse(data)
    }

    static func parse(_ data: Data) throws -> ClaudeUsage {
        let raw = try JSONDecoder().decode(Raw.self, from: data)
        if let list = raw.limits, !list.isEmpty {
            return ClaudeUsage(limits: list.enumerated().map { i, l in
                Limit(id: "\(i)-\(l.kind ?? "")-\(l.scope_key ?? "")",
                      label: label(kind: l.kind, group: l.group, model: l.scope?.model?.display_name),
                      percent: l.percent_precise ?? l.percent ?? 0,
                      resetsAt: date(l.resets_at),
                      severity: l.severity)
            })
        }
        // Older response shape.
        var limits: [Limit] = []
        if let w = raw.five_hour { limits.append(Limit(id: "five_hour", label: "현재 세션 (5시간)", percent: w.utilization ?? 0, resetsAt: date(w.resets_at))) }
        if let w = raw.seven_day { limits.append(Limit(id: "seven_day", label: "주간 (모든 모델)", percent: w.utilization ?? 0, resetsAt: date(w.resets_at))) }
        if let w = raw.seven_day_opus { limits.append(Limit(id: "seven_day_opus", label: "주간 (Opus)", percent: w.utilization ?? 0, resetsAt: date(w.resets_at))) }
        if let w = raw.seven_day_sonnet { limits.append(Limit(id: "seven_day_sonnet", label: "주간 (Sonnet)", percent: w.utilization ?? 0, resetsAt: date(w.resets_at))) }
        return ClaudeUsage(limits: limits)
    }

    private static func label(kind: String?, group: String?, model: String?) -> String {
        switch kind {
        case "session": return "현재 세션 (5시간)"
        case "weekly_all": return "주간 (모든 모델)"
        case "weekly_scoped": return "주간 (\(model ?? "일부 모델"))"
        default:
            if let model { return "\(group == "weekly" ? "주간" : kind ?? "한도") (\(model))" }
            return group == "weekly" ? "주간" : (group == "session" ? "현재 세션" : (kind ?? "한도"))
        }
    }

    private static func date(_ s: String?) -> Date? {
        guard let s else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s) ?? ISO8601DateFormatter().date(from: s)
    }

    /// Reads Claude Code's OAuth access token from the login keychain (macOS may ask to allow it).
    private static func accessToken() async throws -> String {
        let r = try await Shell.run("security", ["find-generic-password", "-s", "Claude Code-credentials", "-w"])
        guard r.status == 0 else { throw UsageError.noCredentials }
        struct Creds: Decodable {
            struct OAuth: Decodable { let accessToken: String; let expiresAt: Double? }
            let claudeAiOauth: OAuth?
        }
        guard let oauth = (try? JSONDecoder().decode(Creds.self, from: Data(r.stdout.utf8)))?.claudeAiOauth else {
            throw UsageError.noCredentials
        }
        if let exp = oauth.expiresAt, exp / 1000 < Date().timeIntervalSince1970 { throw UsageError.tokenExpired }
        return oauth.accessToken
    }

    private struct Raw: Decodable {
        struct Window: Decodable { let utilization: Double?; let resets_at: String? }
        struct L: Decodable {
            struct Scope: Decodable { struct Model: Decodable { let display_name: String? }; let model: Model? }
            let kind: String?
            let group: String?
            let percent: Double?
            let percent_precise: Double?
            let severity: String?
            let resets_at: String?
            let scope: Scope?
            let scope_key: String?
        }
        let five_hour: Window?
        let seven_day: Window?
        let seven_day_opus: Window?
        let seven_day_sonnet: Window?
        let limits: [L]?
    }
}

public enum UsageError: LocalizedError {
    case noCredentials
    case tokenExpired
    case http(Int)

    public var errorDescription: String? {
        switch self {
        case .noCredentials: return "Claude 구독 로그인 정보를 찾지 못했습니다. (API 키·Bedrock·Vertex 사용 시에는 한도 정보가 없습니다)"
        case .tokenExpired: return "로그인 토큰이 만료되었습니다. 터미널에서 claude를 한 번 실행하면 갱신됩니다."
        case .http(let s): return "사용량을 불러오지 못했습니다 (HTTP \(s))."
        }
    }
}
