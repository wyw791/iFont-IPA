import SwiftUI
import CoreText

/// 字体库页（合并 FontLens 导入 + iFont 字体库，统一一套）：
/// 导入字体文件 / zip 字体包 / 整个文件夹，按导入的压缩包分组管理
/// （包名标题 + 面数 + 总大小，可折叠展开、整组删除），
/// 支持多选模式（全选 / 取消全选 / 删除所选），点选后预览与转换共用。
struct LibraryView: View {
    let theme: AppTheme
    @Binding var selectedTab: Int
    @EnvironmentObject var appState: AppState
    @State private var showImporter = false
    /// 多选模式与已选条目 id。
    @State private var selectionMode = false
    @State private var selectedIDs: Set<String> = []
    /// 已折叠的包名；nil 表示未手动折叠过（默认只展开第一个包，
    /// 265 面那种大包不会一进页面就铺满整屏）。
    @State private var collapsedPackages: Set<String>? = nil
    /// 待确认删除（整组 / 多选 / 单个共用一个确认弹窗）。
    @State private var pendingDelete: PendingDelete? = nil

    private struct PendingDelete: Identifiable {
        let id = UUID()
        let title: String
        let message: String
        let entryIDs: Set<String>
    }

    /// 一个导入包的分组（过滤后的条目）。
    private struct PackageGroup: Identifiable {
        let name: String
        let entries: [FontEntry]
        var id: String { name }
        /// 总大小按文件去重（TTC 多面共享同一文件，不重复计数）。
        var totalBytes: Int {
            var seen: [String: Int] = [:]
            for e in entries { seen[e.fileName] = e.fileBytes }
            return seen.values.reduce(0, +)
        }
        var sizeText: String {
            let kb = Double(totalBytes) / 1024.0
            if kb >= 1024 { return String(format: "%.1f MB", kb / 1024.0) }
            return String(format: "%.0f KB", kb)
        }
    }

    private var filtered: [FontEntry] {
        guard !appState.librarySearch.isEmpty else { return appState.entries }
        return appState.entries.filter {
            $0.displayName.localizedCaseInsensitiveContains(appState.librarySearch)
                || $0.family.localizedCaseInsensitiveContains(appState.librarySearch)
                || $0.originalName.localizedCaseInsensitiveContains(appState.librarySearch)
                || $0.packageName.localizedCaseInsensitiveContains(appState.librarySearch)
        }
    }

    /// 按包分组，保持条目原有顺序（新导入的包在前）。
    private var groups: [PackageGroup] {
        var order: [String] = []
        var byName: [String: [FontEntry]] = [:]
        for entry in filtered {
            if byName[entry.packageName] == nil { order.append(entry.packageName) }
            byName[entry.packageName, default: []].append(entry)
        }
        return order.map { PackageGroup(name: $0, entries: byName[$0] ?? []) }
    }

    private var isSearching: Bool { !appState.librarySearch.isEmpty }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    importCard
                    if let message = appState.importMessage {
                        Label(message, systemImage: "info.circle")
                            .font(.footnote).foregroundStyle(theme.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(theme.surface,
                                        in: RoundedRectangle(cornerRadius: 14))
                    }
                    if appState.entries.isEmpty {
                        emptyState
                    } else {
                        libraryHeader
                        if selectionMode { selectionBar }
                        ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                            groupSection(group, index: index)
                        }
                        if filtered.isEmpty {
                            Text("没有匹配「\(appState.librarySearch)」的字体")
                                .font(.footnote).foregroundStyle(theme.muted)
                        }
                    }
                    if !appState.importLog.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("导入诊断（最近一次）")
                                .font(.caption2.bold()).foregroundStyle(theme.muted)
                            Text(appState.importLog)
                                .font(.caption2.monospaced())
                                .foregroundStyle(theme.muted)
                                .textSelection(.enabled)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(theme.surface,
                                    in: RoundedRectangle(cornerRadius: 12))
                    }
                }
                .padding(16)
            }
            .background(theme.bg)
            .navigationTitle("字体库")
            .searchable(text: $appState.librarySearch, prompt: "搜索字体名 / 包名")
            .fontImporter(isPresented: $showImporter, appState: appState)
            .alert("提示", isPresented: Binding(
                get: { appState.errorMessage != nil },
                set: { if !$0 { appState.errorMessage = nil } })) {
                Button("好", role: .cancel) { appState.errorMessage = nil }
            } message: {
                Text(appState.errorMessage ?? "")
            }
            .alert(item: $pendingDelete) { pending in
                Alert(title: Text(pending.title),
                      message: Text(pending.message),
                      primaryButton: .destructive(Text("删除")) {
                          // 等确认弹窗收起动画结束再删：弹窗未消失时整组
                          // 删行（大包几百面）与 LazyVStack 差分叠加会闪退。
                          let ids = pending.entryIDs
                          selectedIDs.subtract(ids)
                          DispatchQueue.main.asyncAfter(
                              deadline: .now() + 0.45) {
                              appState.delete(ids: ids)
                              if appState.entries.isEmpty {
                                  selectionMode = false
                                  selectedIDs = []
                              }
                          }
                      },
                      secondaryButton: .cancel(Text("取消")))
            }
        }
    }

    // MARK: 顶部栏 / 多选栏

    private var libraryHeader: some View {
        HStack(spacing: 10) {
            Text("全部字体（\(appState.entries.count) 面 · \(Set(appState.entries.map { $0.packageName }).count) 个包）")
                .font(.caption.bold()).foregroundStyle(theme.muted)
            Spacer(minLength: 0)
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    selectionMode.toggle()
                    if !selectionMode { selectedIDs = [] }
                }
            } label: {
                Text(selectionMode ? "完成" : "多选")
                    .font(.subheadline.bold()).foregroundStyle(theme.accent)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(theme.accent.opacity(0.12), in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    private var selectionBar: some View {
        HStack(spacing: 10) {
            Button("全选") {
                selectedIDs = Set(filtered.map { $0.id })
            }
            .font(.subheadline.bold()).foregroundStyle(theme.accent)
            Button("取消全选") {
                selectedIDs = []
            }
            .font(.subheadline).foregroundStyle(theme.muted)
            Spacer(minLength: 0)
            Button(role: .destructive) {
                pendingDelete = PendingDelete(
                    title: "删除所选字体？",
                    message: "将删除所选 \(selectedIDs.count) 个字体面（同文件的其他面一并删除），此操作不可恢复。",
                    entryIDs: selectedIDs)
            } label: {
                Label("删除所选（\(selectedIDs.count)）", systemImage: "trash")
                    .font(.subheadline.bold())
                    .foregroundStyle(selectedIDs.isEmpty ? theme.muted : Color.red)
            }
            .disabled(selectedIDs.isEmpty)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(theme.line))
    }

    // MARK: 包分组

    private func isExpanded(_ group: PackageGroup, index: Int) -> Bool {
        if isSearching { return true }
        guard let collapsed = collapsedPackages else { return index == 0 }
        return !collapsed.contains(group.name)
    }

    private func toggleGroup(_ group: PackageGroup, index: Int) {
        var collapsed = collapsedPackages
            ?? Set(groups.dropFirst().map { $0.name })
        if collapsed.contains(group.name) {
            collapsed.remove(group.name)
        } else {
            collapsed.insert(group.name)
        }
        withAnimation(.easeInOut(duration: 0.2)) {
            collapsedPackages = collapsed
        }
    }

    @ViewBuilder
    private func groupSection(_ group: PackageGroup, index: Int) -> some View {
        let expanded = isExpanded(group, index: index)
        VStack(alignment: .leading, spacing: 10) {
            groupHeader(group, index: index, expanded: expanded)
            if expanded {
                ForEach(group.entries) { entry in
                    entryRow(entry)
                }
            }
        }
    }

    private func groupHeader(_ group: PackageGroup, index: Int,
                             expanded: Bool) -> some View {
        // 整组条目（搜索过滤时删除整组仍删全包，不只删搜到的）
        let allIDs = Set(appState.entries
            .filter { $0.packageName == group.name }.map { $0.id })
        let groupSelected = !group.entries.isEmpty
            && group.entries.allSatisfy { selectedIDs.contains($0.id) }
        return HStack(spacing: 10) {
            if selectionMode {
                Button {
                    if groupSelected {
                        selectedIDs.subtract(group.entries.map { $0.id })
                    } else {
                        selectedIDs.formUnion(group.entries.map { $0.id })
                    }
                } label: {
                    Image(systemName: groupSelected
                          ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(groupSelected ? theme.accent : theme.muted)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(groupSelected ? "取消全选此包" : "全选此包")
            }
            Image(systemName: "archivebox.fill")
                .font(.subheadline).foregroundStyle(theme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(group.name)
                    .font(.subheadline.bold()).foregroundStyle(theme.text)
                    .lineLimit(1)
                Text("\(group.entries.count) 面 · \(group.sizeText)")
                    .font(.caption2).foregroundStyle(theme.muted)
            }
            Spacer(minLength: 0)
            if !selectionMode {
                Button(role: .destructive) {
                    pendingDelete = PendingDelete(
                        title: "删除整个字体包？",
                        message: "将删除「\(group.name)」的全部 \(allIDs.count) 个字体面，此操作不可恢复。",
                        entryIDs: allIDs)
                } label: {
                    Image(systemName: "trash")
                        .font(.subheadline).foregroundStyle(Color.red.opacity(0.85))
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("删除整个字体包")
            }
            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                .font(.caption.bold()).foregroundStyle(theme.muted)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(theme.surface2.opacity(0.55),
                    in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(theme.line))
        .contentShape(RoundedRectangle(cornerRadius: 16))
        .onTapGesture { toggleGroup(group, index: index) }
    }

    // MARK: 导入卡 / 空状态

    private var importCard: some View {
        Button {
            showImporter = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "doc.badge.plus")
                    .font(.title2).foregroundStyle(theme.accent)
                VStack(alignment: .leading, spacing: 3) {
                    Text(appState.isImporting ? "导入中…" : "导入字体")
                        .font(.headline).foregroundStyle(theme.text)
                    Text(appState.isImporting && !appState.importStage.isEmpty
                         ? appState.importStage
                         : "字体文件 / zip 字体包 / 整个文件夹，自动识别入库")
                        .font(.caption).foregroundStyle(theme.muted)
                        .lineLimit(1)
                }
                Spacer()
                if appState.isImporting {
                    ProgressView()
                } else {
                    Image(systemName: "chevron.right")
                        .font(.caption.bold()).foregroundStyle(theme.muted)
                }
            }
            .padding(16)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20)
                .stroke(theme.line, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
        }
        .buttonStyle(.plain)
        .disabled(appState.isImporting)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "books.vertical")
                .font(.system(size: 44))
                .foregroundStyle(theme.accent)
            Text("字体库还是空的")
                .font(.headline).foregroundStyle(theme.text)
            Text("导入 TTF / OTF / TTC 字体、zip 字体包，\n或系统字体包解压后的整个文件夹。\n导入后可预览效果、转换导出、离线比对。")
                .font(.subheadline).foregroundStyle(theme.muted)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 24).stroke(theme.line))
    }

    // MARK: 条目行

    private func entryRow(_ entry: FontEntry) -> some View {
        let selected = appState.selectedID == entry.id
        let checked = selectedIDs.contains(entry.id)
        return HStack(spacing: 12) {
                if selectionMode {
                    Image(systemName: checked
                          ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(checked ? theme.accent : theme.muted)
                }
                glyphPreview(entry)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(entry.displayName)
                            .font(.subheadline.bold()).foregroundStyle(theme.text)
                            .lineLimit(1)
                        if selected && !selectionMode {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.caption).foregroundStyle(theme.accent)
                        }
                    }
                    Text("\(entry.family) · \(entry.subfamily) · \(entry.weightLabel)")
                        .font(.caption).foregroundStyle(theme.muted).lineLimit(1)
                    Text("\(entry.numGlyphs) 字形 · \(entry.outlineType)\(entry.isVariable ? "（可变）" : "") · \(entry.sizeText)\(entry.faceCount > 1 ? " · 面 \(entry.faceIndexValue + 1)/\(entry.faceCount)" : "")")
                        .font(.caption2).foregroundStyle(theme.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
                if !selectionMode {
                    VStack(spacing: 8) {
                        Button {
                            appState.select(id: entry.id)
                            selectedTab = 2
                        } label: {
                            Image(systemName: "eye")
                                .foregroundStyle(theme.accent)
                        }
                        Button {
                            appState.select(id: entry.id)
                            selectedTab = 3
                        } label: {
                            Image(systemName: "arrow.left.arrow.right")
                                .foregroundStyle(theme.accent2)
                        }
                    }
                    .font(.subheadline)
                }
            }
            .padding(14)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18)
                .stroke(selectionMode
                        ? (checked ? theme.accent : theme.line)
                        : (selected ? theme.accent : theme.line),
                        lineWidth: (selectionMode ? checked : selected) ? 1.5 : 1))
            .shadow(color: .black.opacity(0.05), radius: 6, x: 0, y: 3)
        .contentShape(RoundedRectangle(cornerRadius: 18))
        .onTapGesture {
            if selectionMode {
                if checked { selectedIDs.remove(entry.id) }
                else { selectedIDs.insert(entry.id) }
            } else {
                appState.select(id: entry.id)
            }
        }
        .contextMenu {
            Button {
                appState.select(id: entry.id)
                selectedTab = 2
            } label: {
                Label("预览效果", systemImage: "eye")
            }
            Button {
                appState.select(id: entry.id)
                selectedTab = 3
            } label: {
                Label("转换导出", systemImage: "arrow.left.arrow.right")
            }
            Button(role: .destructive) {
                pendingDelete = PendingDelete(
                    title: "删除字体？",
                    message: "将删除「\(entry.displayName)」\(entry.faceCount > 1 ? "及其同文件的全部 \(entry.faceCount) 个面" : "")，此操作不可恢复。",
                    entryIDs: [entry.id])
            } label: {
                Label("从字体库删除", systemImage: "trash")
            }
        }
    }

    /// 字形预览大字：用该字体真实渲染「永」字（FontRender 单面提取）。
    private func glyphPreview(_ entry: FontEntry) -> some View {
        GlyphPreviewView(entry: entry, fileURL: appState.fileURL(for: entry),
                         size: 30, color: theme.text)
            .frame(width: 52, height: 52)
            .background(theme.surface2, in: RoundedRectangle(cornerRadius: 14))
    }
}
