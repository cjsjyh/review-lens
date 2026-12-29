import SwiftUI
import AppKit
import ReviewCore

@main
struct ReviewLensApp: App {
    @StateObject private var settings = AppSettings.shared
    @StateObject private var history = HistoryCenter.shared

    init() {
        // A child process exiting early must not kill the app while we write its stdin.
        signal(SIGPIPE, SIG_IGN)
        // Tabs live inside the window (TabStrip), not as macOS window tabs.
        NSWindow.allowsAutomaticWindowTabbing = false
        // Needed when launched as a bare binary (swift run) so the window takes focus.
        NSApplication.shared.setActivationPolicy(.regular)
        DispatchQueue.main.async { NSApplication.shared.activate(ignoringOtherApps: true) }
    }

    var body: some Scene {
        WindowGroup("ReviewLens", id: "review") {
            WindowRoot()
                .environmentObject(settings)
                .environmentObject(history)
                .frame(minWidth: 1000, minHeight: 640)
        }
        // No title bar: the tab strip sits at the very top, next to the window buttons.
        .windowStyle(.hiddenTitleBar)
        .commands { ReviewCommands() }

        Settings {
            PromptSettingsView().environmentObject(settings)
        }
    }
}

/// One window: a tab bar on top and the selected tab's review below.
struct WindowRoot: View {
    @StateObject private var tabs = TabsModel()
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        VStack(spacing: 0) {
            TabStrip()
            Divider()
            // Only the selected tab is rendered; the others keep running in their stores.
            TabContent(store: tabs.selected)
                .id(tabs.selected.id)
        }
        .ignoresSafeArea(.container, edges: .top)
        .environmentObject(tabs)
        .focusedSceneObject(tabs)
        .background(WindowCloseObserver { tabs.shutdownAll() })
        .task { settings.refreshAccount() }
        // Re-check when coming back to the app (e.g. after `claude auth login` in a terminal).
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if (settings.accountCheckedAt.map { Date().timeIntervalSince($0) > 30 } ?? true) { settings.refreshAccount() }
        }
    }
}

private struct TabContent: View {
    @ObservedObject var store: ReviewStore

    var body: some View {
        RootView()
            .environmentObject(store)
            .focusedSceneObject(store)
            .navigationTitle(store.tabTitle)
    }
}

struct RootView: View {
    @EnvironmentObject var store: ReviewStore

    var body: some View {
        if store.input == nil {
            StartView()
        } else {
            ReviewView()
        }
    }
}

struct ReviewCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    @FocusedObject private var tabs: TabsModel?
    @FocusedObject private var store: ReviewStore?

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("새 탭") { tabs?.newTab() }
                .keyboardShortcut("t")
                .disabled(tabs == nil)
            Button("새 창") { openWindow(id: "review") }
                .keyboardShortcut("n")
            Divider()
            Button("이 탭을 처음 화면으로") { store?.reset() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(store?.input == nil)
        }
        CommandGroup(replacing: .saveItem) {
            Button("탭 닫기") { if let tabs { tabs.requestClose(tabs.selected) } }
                .keyboardShortcut("w")
                .disabled(tabs.map { $0.isHome($0.selected) } ?? true)   // the home tab can't be closed
        }
        CommandMenu("탭") {
            Button("다음 탭") { tabs?.selectNext(1) }
                .keyboardShortcut(.tab, modifiers: [.control])
            Button("이전 탭") { tabs?.selectNext(-1) }
                .keyboardShortcut(.tab, modifiers: [.control, .shift])
            Divider()
            ForEach(1..<10) { n in
                Button("탭 \(n)") { tabs?.select(index: n == 9 ? (tabs?.tabs.count ?? 1) - 1 : n - 1) }
                    .keyboardShortcut(KeyEquivalent(Character("\(n)")), modifiers: [.command])
            }
        }
    }
}

/// Runs `onClose` when the hosting window closes (stops every tab's Claude work).
private struct WindowCloseObserver: NSViewRepresentable {
    var onClose: () -> Void

    final class Coordinator {
        var observer: NSObjectProtocol?
        deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let onClose = self.onClose
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            window.tabbingMode = .disallowed
            context.coordinator.observer = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification, object: window, queue: .main
            ) { _ in onClose() }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
