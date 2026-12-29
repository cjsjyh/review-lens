import SwiftUI
import AppKit
import ReviewCore

/// Compact account indicator for the tab bar; click for details.
struct AccountChip: View {
    @EnvironmentObject var settings: AppSettings
    @State private var showDetails = false

    var body: some View {
        Button { showDetails.toggle() } label: {
            HStack(spacing: 5) {
                Circle().fill(statusColor).frame(width: 7, height: 7)
                Text(label).font(.caption).lineLimit(1).truncationMode(.middle)
            }
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(Color.secondary.opacity(0.12)))
            .frame(maxWidth: 260)
        }
        .buttonStyle(.plain)
        .tooltip("연결된 Claude 계정")
        .popover(isPresented: $showDetails, arrowEdge: .bottom) {
            AccountDetails().padding(14).frame(width: 340)
        }
        .onChange(of: showDetails) { _, open in if open { settings.refreshAccount(); settings.refreshUsage() } }
    }

    private var label: String {
        if settings.account == nil && settings.isLoadingAccount { return "Claude 확인 중…" }
        guard let a = settings.account else { return "Claude 확인 실패" }
        guard a.loggedIn else { return "Claude 로그인 필요" }
        return a.email ?? a.orgName ?? "Claude 연결됨"
    }

    private var statusColor: Color {
        guard let a = settings.account else { return settings.isLoadingAccount ? .gray : .red }
        return a.loggedIn ? .green : .orange
    }
}

/// Full account info; used in the popover and the settings window.
struct AccountDetails: View {
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Claude 계정", systemImage: "person.crop.circle").font(.headline)
                Spacer()
                if settings.isLoadingAccount || settings.isLoadingUsage { ProgressView().controlSize(.small) }
                Button { settings.refreshAccount(); settings.refreshUsage() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless)
                    .disabled(settings.isLoadingAccount || settings.isLoadingUsage)
                    .tooltip("계정 정보와 사용량 다시 확인")
            }

            if let a = settings.account {
                if a.loggedIn {
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                        row("계정", a.email ?? "-")
                        if let org = a.orgName, !org.isEmpty { row("조직", org) }
                        if let plan = a.planLabel { row("플랜", plan) }
                        row("인증", authText(a))
                        if let exp = a.expiresAt { row("로그인 만료", exp.formatted(date: .abbreviated, time: .shortened)) }
                    }
                    .font(.callout)
                    if a.subscriptionType?.isEmpty == false { usageSection }
                    Text("분석·질문은 이 계정의 Claude Code 사용량으로 처리됩니다.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Label("claude CLI가 로그인되어 있지 않습니다.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange).font(.callout)
                    loginHint
                }
            } else if let err = settings.accountError {
                Label("계정 정보를 확인하지 못했습니다.", systemImage: "xmark.octagon.fill")
                    .foregroundStyle(.red).font(.callout)
                Text(err).font(.caption).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(4)
                if Shell.which("claude") == nil {
                    Text("claude CLI를 찾을 수 없습니다. Claude Code를 설치하세요.").font(.caption)
                }
            } else {
                Text("확인 중…").foregroundStyle(.secondary)
            }

            if let t = settings.accountCheckedAt {
                Text("마지막 확인: \(t.formatted(date: .omitted, time: .standard))")
                    .font(.caption2).foregroundStyle(.tertiary)
            }
        }
    }

    @ViewBuilder private var usageSection: some View {
        Divider()
        Text("사용량").font(.subheadline.weight(.semibold))
        if let u = settings.usage, !u.limits.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(u.limits) { l in UsageRow(limit: l) }
            }
        } else if let err = settings.usageError {
            Text(err).font(.caption).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(3)
        } else if settings.isLoadingUsage {
            Text("불러오는 중…").font(.caption).foregroundStyle(.secondary)
        } else {
            Text("표시할 한도 정보가 없습니다.").font(.caption).foregroundStyle(.secondary)
        }
        if settings.usage != nil, let err = settings.usageError {
            Text("최신 값을 불러오지 못해 이전 값을 표시합니다: \(err)").font(.caption2).foregroundStyle(.orange).lineLimit(2)
        }
    }

    private func row(_ k: String, _ v: String) -> some View {
        GridRow {
            Text(k).foregroundStyle(.secondary)
            Text(v).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
        }
    }

    private func authText(_ a: ClaudeAccount) -> String {
        var parts: [String] = []
        if let m = a.authMethod, !m.isEmpty { parts.append(m) }
        if let p = a.providerLabel { parts.append(p) }
        return parts.isEmpty ? "-" : parts.joined(separator: " · ")
    }

    private var loginHint: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("터미널에서 로그인한 뒤 다시 확인을 누르세요:").font(.caption)
            HStack {
                Text("claude auth login").font(.caption.monospaced())
                    .padding(4).background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
                Button("복사") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString("claude auth login", forType: .string)
                }
                .buttonStyle(.borderless).font(.caption)
                .tooltip("명령어를 클립보드에 복사")
            }
        }
    }
}

/// One plan limit: label, percent, bar and reset time.
private struct UsageRow: View {
    let limit: ClaudeUsage.Limit

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(limit.label).font(.callout)
                Spacer()
                Text("\(Int(limit.percent.rounded()))%").font(.callout.monospacedDigit().weight(.medium))
            }
            ProgressView(value: min(max(limit.percent, 0), 100), total: 100)
                .progressViewStyle(.linear)
                .tint(color)
            if let r = limit.resetsAt {
                Text("초기화: \(resetText(r))").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .tooltip("\(limit.label) 한도의 \(String(format: "%.1f", limit.percent))% 사용")
    }

    private var color: Color {
        switch limit.severity {
        case "critical": return .red
        case "warning": return .orange
        default: return limit.percent >= 90 ? .red : limit.percent >= 75 ? .orange : .accentColor
        }
    }

    private func resetText(_ d: Date) -> String {
        let cal = Calendar.current
        let time = d.formatted(date: .omitted, time: .shortened)
        let rel = d.formatted(.relative(presentation: .named))
        if cal.isDateInToday(d) { return "오늘 \(time) (\(rel))" }
        return "\(d.formatted(.dateTime.month().day().weekday(.abbreviated))) \(time) (\(rel))"
    }
}
