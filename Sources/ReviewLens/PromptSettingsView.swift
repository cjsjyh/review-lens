import SwiftUI
import ReviewCore

/// Settings window (⌘,): edit the review prompt's guidelines and pick the model.
struct PromptSettingsView: View {
    @EnvironmentObject var settings: AppSettings
    @State private var showFixedPart = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("리뷰 프롬프트").font(.title2.bold())
                if settings.isCustomPrompt {
                    Text("수정됨").font(.caption.bold()).foregroundStyle(.white)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(.orange))
                }
                Spacer()
                Picker("모델", selection: $settings.model) {
                    ForEach(AppSettings.models, id: \.id) { Text($0.label).tag($0.id) }
                }
                .fixedSize()
            }
            Text("리뷰어 역할, 설명 방식, 문제로 지적할 기준을 자유롭게 바꿀 수 있습니다. 다음 분석(새 리뷰 또는 다시 분석)부터 적용됩니다.")
                .font(.callout).foregroundStyle(.secondary)

            TextEditor(text: $settings.reviewGuidelines)
                .font(.system(size: 13, design: .monospaced))
                .padding(6)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
                .frame(minHeight: 280)

            HStack {
                Button("기본 프롬프트로 되돌리기") { settings.reviewGuidelines = ClaudeService.defaultGuidelines }
                    .tooltip("편집한 리뷰 프롬프트를 버리고 기본값으로")
                    .disabled(!settings.isCustomPrompt)
                Spacer()
                Text("\(settings.reviewGuidelines.count)자").font(.caption).foregroundStyle(.secondary)
            }

            Divider()
            AccountDetails()
            Divider()

            DisclosureGroup("항상 함께 전달되는 부분 (수정 불가)", isExpanded: $showFixedPart) {
                Text("""
                프롬프트 뒤에 아래 내용이 자동으로 붙습니다. 화면에 설명과 문제 위치를 정확히 표시하기 위해 필요한 부분입니다.

                • 변경 정보: PR 제목, base/head, 작성자 설명
                • 조사 방법: 로컬 저장소가 있으면 Read/Grep/Glob, git show/grep/log 로 영향 범위 확인
                • 출력 형식: summary / hunkNotes(모든 hunk, hunkId) / issues(file, line, hunkId, severity …)
                • diff: hunk ID 와 줄 번호(n<번호>, o<번호>)가 붙은 변경 내용
                """)
                .font(.callout).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 4)
            }
        }
        .padding(20)
        .task { settings.refreshAccount(); settings.refreshUsage() }
        .frame(minWidth: 640, minHeight: 680)
    }
}
