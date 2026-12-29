import SwiftUI
import AppKit
import ReviewCore

struct ChatView: View {
    @EnvironmentObject var store: ReviewStore
    @FocusState private var inputFocused: Bool
    @State private var keyMonitor: Any?

    private let suggestions = [
        "이 PR에서 가장 위험한 변경은 무엇인가요?",
        "테스트가 추가로 필요한 부분을 알려주세요.",
        "하위 호환성이 깨지는 부분이 있나요?",
    ]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("Claude에게 질문", systemImage: "bubble.left.and.bubble.right").font(.headline)
                Spacer()
                if !store.chat.isEmpty {
                    Button("지우기") { store.chat = [] }.buttonStyle(.borderless).font(.caption)
                        .tooltip("질문과 답변 기록 지우기")
                        .disabled(store.isAsking)
                }
                Button { withAnimation { store.showChat = false } } label: { Image(systemName: "chevron.right.2") }
                    .buttonStyle(.borderless)
                    .tooltip("질문 창 접기 (⌘J)")
            }
            .padding(12)
            Divider()

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if store.chat.isEmpty { emptyState }
                        ForEach(store.chat) { msg in
                            // Equatable: finished answers are not redrawn while a new one streams in.
                            MessageBubble(message: msg, isStreaming: store.isAsking && msg.id == store.chat.last?.id)
                                .equatable()
                                .id(msg.id)
                        }
                    }
                    .padding(12)
                }
                .onChange(of: store.chat.last?.text) { _, _ in
                    if let id = store.chat.last?.id { proxy.scrollTo(id, anchor: .bottom) }
                }
            }

            Divider()
            inputArea
        }
        .onChange(of: store.chatDraft) { _, new in
            if !new.isEmpty { inputFocused = true }
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(store.result == nil && store.isAnalyzing
                 ? "분석이 끝나면 분석 내용을 기억한 상태로 답변합니다. 지금 질문하면 diff만 보고 답변합니다."
                 : "변경사항에 대해 궁금한 점을 물어보세요. 분석 결과와 저장소 코드를 참고해 답변합니다.")
                .font(.callout).foregroundStyle(.secondary)
            ForEach(suggestions, id: \.self) { s in
                Button { store.ask(s) } label: {
                    Text(s).font(.callout).multilineTextAlignment(.leading)
                        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .tooltip("이 질문을 바로 보내기")
            }
        }
    }

    private var inputArea: some View {
        VStack(alignment: .trailing, spacing: 6) {
            TextField("질문을 입력하세요 (↩ 전송, ⇧↩ 줄바꿈)", text: $store.chatDraft, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(2...8)
                .focused($inputFocused)
                .onAppear(perform: installNewlineMonitor)
                .onDisappear(perform: removeNewlineMonitor)
                .padding(8)
                .background(.background, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
            HStack {
                if case .file(let id) = store.selection, let f = store.file(id) {
                    Text("참고 위치: \((f.path as NSString).lastPathComponent)")
                        .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if store.isAsking {
                    Button("중지") { store.cancelChat() }
                        .tooltip("답변 생성 중지")
                } else {
                    Button("전송") { store.ask(store.chatDraft) }
                        .keyboardShortcut(.return, modifiers: .command)
                        .tooltip("질문 보내기 (↩)")
                        .buttonStyle(.borderedProminent)
                        .disabled(store.chatDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .padding(12)
    }

    /// While the question box is focused: Return sends, Shift+Return adds a line at the cursor.
    /// (A vertical TextField on macOS ignores Shift+Return; only Option+Return adds a line.)
    private func installNewlineMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let mods = event.modifierFlags.intersection([.shift, .command, .option, .control])
            guard inputFocused,
                  event.keyCode == 36 || event.keyCode == 76,               // Return / keypad Enter
                  mods.isEmpty || mods == .shift,                           // ⌘↩ goes to the 전송 button
                  let editor = event.window?.firstResponder as? NSTextView
            else { return event }
            if mods == .shift {
                guard !editor.hasMarkedText() else { return event }          // let the IME finish composing
                editor.insertNewlineIgnoringFieldEditor(nil)
                return nil
            }
            // Return while a Korean syllable is still being composed: commit it, then send,
            // so "안녕↩" sends "안녕" in one press.
            if editor.hasMarkedText() {
                editor.unmarkText()
                editor.inputContext?.discardMarkedText()
            }
            DispatchQueue.main.async {   // after the committed text reaches chatDraft
                guard !store.isAsking,
                      !store.chatDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                store.ask(store.chatDraft)
            }
            return nil
        }
    }

    private func removeNewlineMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }
}

struct MessageBubble: View, Equatable {
    let message: ChatMessage
    let isStreaming: Bool

    var body: some View {
        VStack(alignment: message.role == .user ? .trailing : .leading, spacing: 4) {
            if message.role == .assistant && !message.activity.isEmpty {
                DisclosureGroup("코드 \(message.activity.count)곳 확인") {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(message.activity.enumerated()), id: \.offset) { _, a in
                            Text(a).font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                .font(.caption)
            }
            if message.text.isEmpty && isStreaming {
                HStack(spacing: 6) { ProgressView().controlSize(.small); Text("생각 중…").font(.caption).foregroundStyle(.secondary) }
            } else {
                content
                    .padding(10)
                    .background(bubbleColor, in: RoundedRectangle(cornerRadius: 10))
                    .foregroundStyle(message.isError ? .red : .primary)
            }
        }
        .frame(maxWidth: .infinity, alignment: message.role == .user ? .trailing : .leading)
    }

    private var bubbleColor: Color {
        message.role == .user ? Color.accentColor.opacity(0.15) : Color.gray.opacity(0.1)
    }

    @ViewBuilder
    private var content: some View {
        if message.role == .assistant && !message.isError {
            MarkdownView(text: message.text)
        } else {
            Text(message.text)
                .textSelection(.enabled)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
