import SwiftUI
import AppKit
import ReviewCore

/// The tabs of one window. Each tab is an independent ReviewStore, so reviews run side by side.
@MainActor
final class TabsModel: ObservableObject {
    @Published private(set) var tabs: [ReviewStore]
    @Published var selectedId: UUID
    /// A busy tab waiting for close confirmation.
    @Published var pendingClose: ReviewStore?

    /// The pinned home tab (start form + recent reviews). Always first, never closed, never holds a review.
    let home: ReviewStore

    init() {
        home = ReviewStore()
        tabs = [home]
        selectedId = home.id
    }

    func isHome(_ s: ReviewStore) -> Bool { s.id == home.id }

    /// The tab a review requested from `s` should run in: the home tab opens a new tab for it.
    func reviewTarget(from s: ReviewStore) -> ReviewStore {
        guard isHome(s) else { return s }
        newTab()
        return selected
    }

    func selectHome() { selectedId = home.id }

    /// Opens one tab per PR and reviews them all at once (`parallel`) or one after another. In
    /// sequential mode the later tabs wait as "queued"; closing one skips it. Started from an empty
    /// (non-home) tab, that tab takes the first PR.
    func startBatch(urls: [String], repoPath: String?, parallel: Bool, from origin: ReviewStore) {
        guard !urls.isEmpty else { return }
        let reuse = !isHome(origin)
        let stores = (reuse ? [origin] : []) + (0..<(urls.count - (reuse ? 1 : 0))).map { _ in ReviewStore() }
        let insertAt = (tabs.firstIndex { $0.id == origin.id } ?? tabs.count - 1) + 1
        tabs.insert(contentsOf: reuse ? Array(stores.dropFirst()) : stores, at: min(insertAt, tabs.count))
        selectedId = stores[0].id
        let sources = urls.map { ReviewSource.pullRequest(url: $0, repoPath: repoPath) }
        if parallel {
            for (store, source) in zip(stores, sources) { store.start(source) }
            return
        }
        for (store, url) in zip(stores, urls) { store.queuedURL = url }
        Task {
            for (store, source) in zip(stores, sources) {
                // Skip tabs closed or reused for something else while waiting.
                guard store.queuedURL != nil, tabs.contains(where: { $0.id == store.id }) else { continue }
                await store.startAndWait(source)
            }
        }
    }

    var selected: ReviewStore { tabs.first { $0.id == selectedId } ?? tabs[0] }

    func newTab() {
        let s = ReviewStore()
        tabs.append(s)
        selectedId = s.id
    }

    func select(_ s: ReviewStore) { selectedId = s.id }

    func select(index: Int) {
        guard tabs.indices.contains(index) else { return }
        selectedId = tabs[index].id
    }

    func selectNext(_ offset: Int) {
        guard let i = tabs.firstIndex(where: { $0.id == selectedId }) else { return }
        selectedId = tabs[(i + offset + tabs.count) % tabs.count].id
    }

    func store(forRecord id: UUID) -> ReviewStore? { tabs.first { $0.currentRecordId == id } }

    /// Asks first if the tab is still working.
    func requestClose(_ s: ReviewStore) {
        guard !isHome(s) else { return }
        if s.isAnalyzing || s.isAsking || s.isLoadingDiff || s.isPosting { pendingClose = s } else { close(s) }   // a queued tab closes without asking
    }

    func close(_ s: ReviewStore) {
        pendingClose = nil
        guard !isHome(s), let i = tabs.firstIndex(where: { $0.id == s.id }) else { return }
        s.shutdown()
        tabs.remove(at: i)
        if selectedId == s.id { selectedId = tabs[min(i, tabs.count - 1)].id }
    }

    func shutdownAll() { tabs.forEach { $0.shutdown() } }
}

struct TabStrip: View {
    @EnvironmentObject var tabs: TabsModel
    @State private var isFullScreen = false

    var body: some View {
        HStack(spacing: 0) {
            HomeTabButton(isSelected: tabs.selectedId == tabs.home.id)
                .padding(.leading, isFullScreen ? 6 : 76)   // room for the close/minimize/zoom buttons
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(Array(tabs.tabs.enumerated()).dropFirst(), id: \.element.id) { index, store in
                        TabButton(store: store, index: index, isSelected: store.id == tabs.selectedId)
                    }
                }
                .padding(.horizontal, 6)
            }
            Button { tabs.newTab() } label: {
                Image(systemName: "plus").frame(width: 26, height: 24)
            }
            .buttonStyle(.borderless)
            .tooltip("새 탭 (⌘T)")
            AccountChip()
                .padding(.leading, 6)
                .padding(.trailing, 10)
        }
        .frame(height: 32)   // window buttons are centered ~14pt from the top
        .background(WindowDragArea())
        .background(.bar)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { _ in isFullScreen = true }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { _ in isFullScreen = false }
        .confirmationDialog(
            "이 탭은 아직 작업 중입니다.",
            isPresented: Binding(get: { tabs.pendingClose != nil }, set: { if !$0 { tabs.pendingClose = nil } })
        ) {
            Button("작업 중단하고 닫기", role: .destructive) { if let s = tabs.pendingClose { tabs.close(s) } }
            Button("취소", role: .cancel) { tabs.pendingClose = nil }
        } message: {
            Text("닫으면 진행 중인 Claude 작업이 중단됩니다. 지금까지의 내용은 최근 리뷰에 저장됩니다.")
        }
    }
}

/// The pinned home tab: icon only, always leftmost, no close button.
private struct HomeTabButton: View {
    @EnvironmentObject var tabs: TabsModel
    let isSelected: Bool
    @State private var hovering = false

    var body: some View {
        Button { tabs.selectHome() } label: {
            Image(systemName: isSelected ? "house.fill" : "house")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                .frame(width: 34, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 7)
                        .fill(isSelected ? Color(nsColor: .controlBackgroundColor) : (hovering ? Color.secondary.opacity(0.1) : .clear))
                        .shadow(color: .black.opacity(isSelected ? 0.12 : 0), radius: 1, y: 0.5)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .tooltip("홈: 새 리뷰 시작과 최근 리뷰 (⌘1)")
    }
}

private struct TabButton: View {
    @EnvironmentObject var tabs: TabsModel
    @ObservedObject var store: ReviewStore
    let index: Int
    let isSelected: Bool
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            statusIcon.frame(width: 14)
            Text(store.tabLabel)
                .lineLimit(1)
                .truncationMode(.tail)
                .font(.callout.weight(isSelected ? .semibold : .regular))
            Button { tabs.requestClose(store) } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                    .frame(width: 16, height: 16)
                    .background(Circle().fill(hovering ? Color.secondary.opacity(0.2) : .clear))
            }
            .buttonStyle(.plain)
            .opacity(isSelected || hovering ? 1 : 0)
            .tooltip("탭 닫기 (⌘W)")
        }
        .padding(.leading, 10).padding(.trailing, 6)
        .frame(minWidth: 120, maxWidth: 240, minHeight: 24)
        .background(
            RoundedRectangle(cornerRadius: 7)
                .fill(isSelected ? Color(nsColor: .controlBackgroundColor) : (hovering ? Color.secondary.opacity(0.1) : .clear))
                .shadow(color: .black.opacity(isSelected ? 0.12 : 0), radius: 1, y: 0.5)
        )
        .contentShape(Rectangle())
        .onTapGesture { tabs.select(store) }
        .onHover { hovering = $0 }
        .tooltip(store.input?.title ?? store.queuedURL.map { "대기 중: \($0)" } ?? "새 리뷰")
        .contextMenu {
            Button("탭 닫기") { tabs.requestClose(store) }
            Button("다른 탭 모두 닫기") {
                for t in tabs.tabs where t.id != store.id { tabs.requestClose(t) }
            }
        }
    }

    @ViewBuilder private var statusIcon: some View {
        if store.isAnalyzing || store.isLoadingDiff {
            ProgressView().controlSize(.mini)
        } else if store.queuedURL != nil {
            Image(systemName: "clock").foregroundStyle(.secondary)
        } else if store.isAsking {
            Image(systemName: "ellipsis.bubble").foregroundStyle(.purple)
        } else if store.analysisError != nil {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        } else if store.input == nil {
            Image(systemName: "plus.square.dashed").foregroundStyle(.secondary)
        } else if store.result != nil {
            Image(systemName: store.anchoredIssues.isEmpty ? "checkmark.circle" : "exclamationmark.circle")
                .foregroundStyle(store.anchoredIssues.isEmpty ? .green : .orange)
        } else {
            Image(systemName: "doc.text").foregroundStyle(.secondary)
        }
    }
}

/// Empty tab-bar space behaves like a title bar: drag to move, double-click to zoom/minimize.
private struct WindowDragArea: NSViewRepresentable {
    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                let action = UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") ?? "Maximize"
                if action == "Minimize" { window?.performMiniaturize(nil) } else if action != "None" { window?.performZoom(nil) }
            } else {
                window?.performDrag(with: event)
            }
        }
    }
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}
