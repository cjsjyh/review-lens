import SwiftUI
import ReviewCore

/// Recent reviews on the start screen; click to continue where you left off.
struct HistoryListView: View {
    @EnvironmentObject var store: ReviewStore
    @EnvironmentObject var history: HistoryCenter
    @EnvironmentObject var tabs: TabsModel
    @State private var search = ""
    @State private var confirmClear = false

    private var records: [HistoryRecord] {
        history.records.filter { search.isEmpty || $0.title.localizedCaseInsensitiveContains(search)
            || ($0.prURL ?? $0.repoPath ?? "").localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("최근 리뷰", systemImage: "clock.arrow.circlepath").font(.headline)
                Spacer()
                Button("모두 지우기") { confirmClear = true }.buttonStyle(.borderless).font(.caption)
                    .tooltip("저장된 리뷰 기록 모두 삭제 (확인 후)")
                    .disabled(history.records.isEmpty)
            }
            .padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 8)
            if history.records.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "clock").font(.largeTitle).foregroundStyle(.tertiary)
                    Text("아직 리뷰 기록이 없습니다.").foregroundStyle(.secondary)
                    Text("리뷰를 시작하면 자동으로 저장되고,\n여기서 다시 열어 이어서 진행할 수 있습니다.")
                        .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
            TextField("검색", text: $search).textFieldStyle(.roundedBorder).padding(.horizontal, 14).padding(.bottom, 8)
            List(records) { r in
                // Open in a tab of this window → jump to it. Open in another window → can't open here.
                let openTab = tabs.store(forRecord: r.id)
                let openElsewhere = history.openIds.contains(r.id)
                Button { if let openTab { tabs.select(openTab) } else { tabs.reviewTarget(from: store).open(r) } } label: {
                    HistoryRow(record: r, openElsewhere: openElsewhere, inThisWindow: openTab != nil)
                }
                    .buttonStyle(.plain)
                    .tooltip(openTab != nil ? "열려 있는 탭으로 이동" : openElsewhere ? "다른 창에서 열려 있음" : "이 리뷰 열기 (우클릭: 더 보기)")
                    .disabled(openElsewhere && openTab == nil)
                    .contextMenu {
                        Button(openTab != nil ? "탭으로 이동" : "열기") {
                            if let openTab { tabs.select(openTab) } else { tabs.reviewTarget(from: store).open(r) }
                        }.disabled(openElsewhere && openTab == nil)
                        Button("새 탭에서 열기") { tabs.newTab(); tabs.selected.open(r) }.disabled(openElsewhere)
                        Button("최신 변경사항으로 새로 리뷰") { tabs.reviewTarget(from: store).start(r.source) }
                        Divider()
                        Button("기록 삭제", role: .destructive) { history.delete(r) }.disabled(openElsewhere)
                    }
            }
            .listStyle(.inset)
            }
        }
        .confirmationDialog("최근 리뷰 기록을 모두 지울까요?", isPresented: $confirmClear) {
            Button("모두 지우기", role: .destructive) { history.clear() }
            Button("취소", role: .cancel) {}
        } message: {
            Text("저장된 분석 결과, 확인 표시, 질문 내용이 삭제됩니다. 되돌릴 수 없습니다.")
        }
    }
}

struct HistoryRow: View {
    let record: HistoryRecord
    var openElsewhere = false
    var inThisWindow = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: record.prURL != nil ? "arrow.triangle.pull" : "arrow.triangle.branch")
                    .foregroundStyle(.secondary)
                Text(record.title).font(.callout.weight(.medium)).lineLimit(2)
                if openElsewhere {
                    Text(inThisWindow ? "탭에서 열림 · 클릭하면 이동" : "다른 창에서 열림").font(.caption2.bold()).foregroundStyle(.white)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Capsule().fill(Color.accentColor))
                }
            }
            Text(subtitle).font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            HStack(spacing: 8) {
                ProgressView(value: Double(record.reviewedPaths.count), total: Double(max(record.fileCount, 1)))
                    .frame(width: 60)
                Text("확인 \(record.reviewedPaths.count)/\(record.fileCount)").font(.caption2).monospacedDigit()
                if record.result == nil {
                    Text("분석 없음").font(.caption2).foregroundStyle(.orange)
                } else {
                    Text("문제 \(record.issueCount)").font(.caption2)
                }
                if !record.chat.isEmpty {
                    Label("\(record.chat.filter { $0.role == "user" }.count)", systemImage: "bubble.left").font(.caption2)
                }
                Spacer()
                Text(record.updatedAt, format: .relative(presentation: .named)).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    private var subtitle: String {
        if let url = record.prURL { return url.replacingOccurrences(of: "https://", with: "") }
        let repo = (record.repoPath.map { ($0 as NSString).lastPathComponent }) ?? ""
        return "\(repo)  \(record.baseRef)...\(record.headRef)"
    }
}
