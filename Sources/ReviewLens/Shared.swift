import Foundation
import SwiftUI
import ReviewCore

/// App-wide settings shared by every tab (model, review prompt).
@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    static let models: [(id: String, label: String)] = [
        ("", "기본 (Claude Code 설정)"), ("fable", "Fable"), ("opus", "Opus"), ("sonnet", "Sonnet"), ("haiku", "Haiku"),
    ]

    @Published var model: String = UserDefaults.standard.string(forKey: "model") ?? "" {
        didSet { UserDefaults.standard.set(model, forKey: "model") }
    }

    /// Editable guidelines part of the review prompt.
    @Published var reviewGuidelines: String = UserDefaults.standard.string(forKey: "reviewGuidelines") ?? ClaudeService.defaultGuidelines {
        didSet { UserDefaults.standard.set(reviewGuidelines, forKey: "reviewGuidelines") }
    }

    var isCustomPrompt: Bool { reviewGuidelines != ClaudeService.defaultGuidelines }

    var service: ClaudeService { ClaudeService(model: model.isEmpty ? nil : model, guidelines: reviewGuidelines) }

    // MARK: Claude account (from `claude auth status`)

    @Published private(set) var account: ClaudeAccount?
    @Published private(set) var accountError: String?
    @Published private(set) var isLoadingAccount = false
    @Published private(set) var accountCheckedAt: Date?

    func refreshAccount() {
        guard !isLoadingAccount else { return }
        isLoadingAccount = true
        Task {
            do {
                account = try await ClaudeAccount.load()
                accountError = nil
            } catch {
                account = nil
                accountError = error.localizedDescription
            }
            accountCheckedAt = Date()
            isLoadingAccount = false
        }
    }

    // MARK: Plan usage limits (shown in the account popover)

    @Published private(set) var usage: ClaudeUsage?
    @Published private(set) var usageError: String?
    @Published private(set) var isLoadingUsage = false

    func refreshUsage() {
        guard !isLoadingUsage else { return }
        isLoadingUsage = true
        Task {
            do {
                usage = try await ClaudeUsage.load()
                usageError = nil
            } catch {
                usageError = error.localizedDescription
            }
            isLoadingUsage = false
        }
    }
}

/// Saved reviews, shared by every tab so a review saved in one tab shows up in the others.
@MainActor
final class HistoryCenter: ObservableObject {
    static let shared = HistoryCenter()

    @Published private(set) var records: [HistoryRecord] = HistoryStorage.loadAll()
    /// Records currently open in some tab (to avoid two tabs editing the same review).
    @Published private(set) var openIds: Set<UUID> = []

    func record(_ id: UUID) -> HistoryRecord? { records.first { $0.id == id } }

    func upsert(_ record: HistoryRecord) {
        try? HistoryStorage.save(record)
        records.removeAll { $0.id == record.id }
        records.insert(record, at: 0)
    }

    func delete(_ record: HistoryRecord) {
        HistoryStorage.delete(record.id)
        records.removeAll { $0.id == record.id }
    }

    func clear() {
        for r in records where !openIds.contains(r.id) { HistoryStorage.delete(r.id) }
        records.removeAll { !openIds.contains($0.id) }
    }

    func markOpen(_ id: UUID?, replacing old: UUID?) {
        if let old { openIds.remove(old) }
        if let id { openIds.insert(id) }
    }
}
