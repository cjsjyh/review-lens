import Foundation

/// The account the local `claude` CLI is signed in with (`claude auth status --json`).
public struct ClaudeAccount: Decodable, Equatable {
    public var loggedIn: Bool
    public var authMethod: String?        // e.g. "claude.ai", API key methods
    public var apiProvider: String?       // e.g. "firstParty", "bedrock", "vertex"
    public var email: String?
    public var orgName: String?
    public var subscriptionType: String?  // e.g. "pro", "max", "team", "enterprise"
    public var loginExpiresAt: String?

    public var expiresAt: Date? {
        guard let s = loginExpiresAt else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s) ?? ISO8601DateFormatter().date(from: s)
    }

    /// Short human label for the plan / auth kind.
    public var planLabel: String? {
        if let s = subscriptionType, !s.isEmpty {
            switch s.lowercased() {
            case "pro": return "Pro"
            case "max": return "Max"
            case "team": return "Team"
            case "enterprise": return "Enterprise"
            case "free": return "Free"
            default: return s.capitalized
            }
        }
        if let m = authMethod?.lowercased(), m.contains("key") || m.contains("api") { return "API 키" }
        return nil
    }

    public var providerLabel: String? {
        switch apiProvider?.lowercased() {
        case nil, "firstparty": return nil
        case "bedrock": return "Amazon Bedrock"
        case "vertex": return "Google Vertex AI"
        case let other?: return other
        }
    }

    /// Runs `claude auth status --json`. Throws if the CLI is missing or the output can't be read.
    public static func load() async throws -> ClaudeAccount {
        let r = try await Shell.run("claude", ["auth", "status", "--json"])
        let text = r.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}") else {
            let err = r.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw ClaudeError.badOutput(err.isEmpty ? "claude auth status 응답 없음 (exit \(r.status))" : err)
        }
        return try JSONDecoder().decode(ClaudeAccount.self, from: Data(text[start...end].utf8))
    }
}
