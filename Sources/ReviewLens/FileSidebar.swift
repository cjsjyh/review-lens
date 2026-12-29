import SwiftUI
import ReviewCore

struct Sidebar: View {
    @EnvironmentObject var store: ReviewStore
    @State private var showPicker = false

    var body: some View {
        VStack(spacing: 0) {
            filterBar
            Divider()
            List(selection: $store.selection) {
                overviewRow.tag(SidebarItem.overview)

                let visible = store.visibleFiles
                let pending = visible.filter { !store.isReviewed($0) }
                let done = visible.filter { store.isReviewed($0) }
                let total = store.input?.files.count ?? 0

                Section {
                    ForEach(pending) { f in row(f) }
                    if pending.isEmpty {
                        Text(visible.isEmpty ? "필터와 일치하는 파일이 없습니다." : "모든 파일을 확인했습니다 🎉")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } header: {
                    HStack {
                        Text("변경된 파일 (\(pending.count))")
                        Spacer()
                        Text("확인 \(store.reviewedPaths.count)/\(total)").monospacedDigit()
                    }
                }

                if !done.isEmpty {
                    Section("확인 완료 (\(done.count))") {
                        ForEach(done) { f in row(f) }
                    }
                }
            }
            .listStyle(.sidebar)
        }
    }

    @ViewBuilder private var overviewRow: some View {
        switch store.viewMode {
        case .review:
            Label("문제 목록", systemImage: "exclamationmark.triangle").badge(store.anchoredIssues.count)
        case .explain:
            Label("개요", systemImage: "doc.text.magnifyingglass")
        case .combined:
            Label("개요", systemImage: "doc.text.magnifyingglass").badge(store.anchoredIssues.count)
        }
    }

    private func row(_ f: DiffFile) -> some View {
        FileRow(file: f,
                issues: store.viewMode.showsIssues ? (store.issueCountByFile[f.id] ?? 0) : 0,
                reviewed: Binding(get: { store.isReviewed(f) }, set: { store.setReviewed(f, $0) }))
            .tag(SidebarItem.file(f.id))
            .contextMenu {
                Button(store.isReviewed(f) ? "확인 완료 해제" : "확인 완료로 표시") { store.setReviewed(f, !store.isReviewed(f)) }
                Button("이 파일만 보기") { store.hiddenFilePaths = Set((store.input?.files ?? []).map(\.path)).subtracting([f.path]) }
                Button("목록에서 숨기기") { store.hiddenFilePaths.insert(f.path) }
                Divider()
                Button("경로 복사") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(f.path, forType: .string)
                }
            }
    }

    private var filterBar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "line.3.horizontal.decrease").foregroundStyle(.secondary)
                TextField(store.fileFilterIsRegex ? "정규식 (예: \\.kt$|Service)" : "파일 경로로 필터", text: $store.fileFilterText)
                    .textFieldStyle(.plain)
                    .font(store.fileFilterIsRegex ? .system(.body, design: .monospaced) : .body)
                if !store.fileFilterText.isEmpty {
                    Button { store.fileFilterText = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.borderless).foregroundStyle(.secondary)
                        .tooltip("필터 지우기")
                }
                Toggle(isOn: $store.fileFilterIsRegex) { Text(".*").font(.system(.caption, design: .monospaced).bold()) }
                    .toggleStyle(.button).controlSize(.small)
                    .tooltip("정규식으로 필터 (대소문자 무시)")
                Button { showPicker.toggle() } label: {
                    Image(systemName: store.hiddenFilePaths.isEmpty ? "checklist" : "checklist.checked")
                        .foregroundStyle(store.hiddenFilePaths.isEmpty ? Color.secondary : Color.accentColor)
                }
                .buttonStyle(.borderless)
                .tooltip("표시할 파일 직접 선택")
                .popover(isPresented: $showPicker, arrowEdge: .bottom) { FilePickerPopover() }
            }
            .padding(6)
            .background(RoundedRectangle(cornerRadius: 6).fill(.background))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(store.filterError == nil ? Color.secondary.opacity(0.25) : .red))

            if let err = store.filterError {
                Text(err).font(.caption2).foregroundStyle(.red)
            } else if store.isFiltering, let total = store.input?.files.count {
                HStack {
                    Text("\(store.visibleFiles.count) / \(total)개 표시").font(.caption2).foregroundStyle(.secondary)
                    Spacer()
                    Button("필터 해제") { store.fileFilterText = ""; store.hiddenFilePaths = [] }
                        .buttonStyle(.borderless).font(.caption2)
                        .tooltip("필터와 숨긴 파일을 모두 해제하고 전체 파일 표시")
                }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
    }
}

/// Checkbox list of all files, plus quick toggles by extension and top folder.
struct FilePickerPopover: View {
    @EnvironmentObject var store: ReviewStore
    @State private var search = ""

    private var files: [DiffFile] { store.input?.files ?? [] }

    private var groups: [(label: String, paths: [String])] {
        var byExt: [String: [String]] = [:]
        for f in files {
            let ext = (f.path as NSString).pathExtension
            byExt[ext.isEmpty ? "(확장자 없음)" : ".\(ext)", default: []].append(f.path)
        }
        return byExt.sorted { $0.value.count > $1.value.count }.map { ($0.key, $0.value) }
    }

    private var testPaths: [String] {
        files.map(\.path).filter { p in
            let l = p.lowercased()
            return l.contains("/test/") || l.contains("/tests/") || l.contains("__tests__")
                || l.contains("test.") || l.contains("spec.") || l.contains("_test")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("표시할 파일").font(.headline)
                Spacer()
                Button("전체 선택") { store.hiddenFilePaths = [] }.buttonStyle(.borderless).tooltip("모든 파일 표시")
                Button("전체 해제") { store.hiddenFilePaths = Set(files.map(\.path)) }.buttonStyle(.borderless).tooltip("모든 파일 숨기기")
            }

            // Quick groups
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    if !testPaths.isEmpty { chip("테스트", paths: testPaths) }
                    ForEach(groups, id: \.label) { g in chip(g.label, paths: g.paths) }
                }
            }

            TextField("목록에서 찾기", text: $search).textFieldStyle(.roundedBorder)

            List {
                ForEach(files.filter { search.isEmpty || $0.path.localizedCaseInsensitiveContains(search) }) { f in
                    Toggle(isOn: Binding(
                        get: { !store.hiddenFilePaths.contains(f.path) },
                        set: { on in if on { store.hiddenFilePaths.remove(f.path) } else { store.hiddenFilePaths.insert(f.path) } }
                    )) {
                        HStack(spacing: 6) {
                            StatusBadge(status: f.status)
                            Text(f.path).font(.caption).lineLimit(1).truncationMode(.head)
                        }
                    }
                    .toggleStyle(.checkbox)
                }
            }
            .listStyle(.plain)
            .frame(height: 300)
        }
        .padding(12)
        .frame(width: 420)
    }

    /// Toggles a group: if all visible → hide all; otherwise show all.
    private func chip(_ label: String, paths: [String]) -> some View {
        let allShown = paths.allSatisfy { !store.hiddenFilePaths.contains($0) }
        return Button {
            if allShown { store.hiddenFilePaths.formUnion(paths) } else { store.hiddenFilePaths.subtract(paths) }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: allShown ? "checkmark.circle.fill" : "circle")
                Text("\(label) \(paths.count)")
            }
            .font(.caption)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(allShown ? Color.accentColor.opacity(0.15) : Color.secondary.opacity(0.1)))
        }
        .buttonStyle(.plain)
        .tooltip(allShown ? "\(label) 파일 \(paths.count)개 숨기기" : "\(label) 파일 \(paths.count)개 모두 표시")
    }
}

struct FileRow: View {
    let file: DiffFile
    let issues: Int
    @Binding var reviewed: Bool

    var body: some View {
        HStack(spacing: 6) {
            Toggle("", isOn: $reviewed).toggleStyle(.checkbox).labelsHidden()
                .tooltip(reviewed ? "확인 완료 해제" : "확인 완료로 표시")
            StatusBadge(status: file.status)
            VStack(alignment: .leading, spacing: 1) {
                Text((file.path as NSString).lastPathComponent).lineLimit(1)
                    .strikethrough(reviewed, color: .secondary)
                let dir = (file.path as NSString).deletingLastPathComponent
                if !dir.isEmpty {
                    Text(dir).font(.caption2).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                }
            }
            .opacity(reviewed ? 0.6 : 1)
            Spacer(minLength: 4)
            if issues > 0 {
                Text("\(issues)")
                    .font(.caption2.bold()).foregroundStyle(.white)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Capsule().fill(.orange))
            }
            Text("+\(file.additions)").font(.caption2.monospacedDigit()).foregroundStyle(.green)
            Text("-\(file.deletions)").font(.caption2.monospacedDigit()).foregroundStyle(.red)
        }
        .tooltip(file.path)
    }
}
