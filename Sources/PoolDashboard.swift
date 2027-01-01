import SwiftUI

enum PoolInk {
    static let canvas = ink(0xF2F5F8, 0x13171D)
    static let surface = ink(0xFFFFFF, 0x20262E)
    static let base = surface
    static let panel = ink(0xF7F9FB, 0x1B2027)
    static let focus = ink(0x006D78, 0x72DEDB)
    static let muted = ink(0x57677A, 0xB3BDCA)
    static let secondary = ink(0x647488, 0xA7B2C2)
    static let accent = ink(0x007D85, 0x67D6D3)
    static let warning = ink(0xA74B10, 0xFFB772)
    static let online = ink(0x08754F, 0x72E2B5)
    static let folder = ink(0x346ED0, 0x82B7FF)
    static let rule = ink(0x20334B, 0xD7EAFF).opacity(0.105)
    static let palette: [Color] = [
        ink(0x047A83, 0x57CBD9), ink(0x7351BC, 0xB39AF1),
        ink(0xA15C09, 0xEDB36B), ink(0x18734B, 0x73CFA6),
        ink(0xB73E60, 0xE0879E), ink(0x3064BD, 0x6699F0),
        ink(0x697316, 0xBFCF75), ink(0x9743A4, 0xD68FDE),
        ink(0x176961, 0x61B399), ink(0xAB532A, 0xE39163)
    ]

    static func ink(_ light: Int, _ dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }

    static func tint(_ index: Int, _ item: PoolSlice) -> Color {
        item.node == nil ? muted : palette[index % palette.count]
    }
}

struct PoolDashboard: View {
    let volume: Volume
    let mode: PoolDashboardMode
    @EnvironmentObject private var lib: LibraryStore
    @AppStorage("PoolMetric") private var metric = PoolMetric.bytes
    @State private var path: [Node] = []
    @State private var selectedID: PoolSlice.ID?
    @State private var results: [PoolMetric: PoolSlice] = [:]
    @State private var previousResults: [PoolMetric: PoolSlice] = [:]

    @State private var failed = false
    @State private var attempt = 0
    @State private var showingInfo = false

    private var folder: Node { path.last ?? volume.root }
    private var title: String { path.last?.name ?? volume.displayName }
    private var isHistory: Bool { mode == .h }
    private var mounted: Bool { lib.isMounted(volume) }
    private var root: PoolSlice? {
        guard let result = results[metric], result.node === folder else { return nil }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                if isHistory {
                    Label("扫描记录", systemImage: "chart.xyaxis.line")
                        .font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    Spacer()
                    let count = lib.history(for: volume).count
                    if count > 0 {
                        Text("最近 \(count) 次扫描").foregroundStyle(PoolInk.muted)
                    }
                } else {
                    breadcrumbs
                    if mode == .c2, let root, !root.children.isEmpty {
                        Text(metric.text(root.value))
                            .font(.system(size: 17, weight: .semibold, design: .rounded)).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.78).layoutPriority(1)
                            .help(metric == .bytes ? "当前目录的已索引容量" : "当前目录的已索引文件数")
                            .accessibilityLabel("当前目录合计 \(metric.text(root.value))")
                    }
                    Picker("统计方式", selection: $metric) {
                        ForEach(PoolMetric.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().pickerStyle(.segmented).frame(width: 134)
                }
            }
            .padding(.horizontal, 17).frame(height: 51)
            PoolInk.rule.frame(height: 1)
            if isHistory {
                PoolHistoryView(volume: volume, entries: lib.history(for: volume))
            } else {
                analysis
                    .containerRelativeFrame(.vertical) { length, _ in max(314, min(730, length - 112)) }
                    .task(id: metric) {
                        let current = folder
                        let key = metric
                        failed = false
                        guard results[key]?.node !== current else { return }
                        do {
                            let result = try await PoolAnalysis(metric: key).read(current)
                            if !Task.isCancelled, current === folder, key == metric { results[key] = result }
                        } catch {
                            if !Task.isCancelled, current === folder, key == metric { failed = true }
                        }
                    }
                    .id(ObjectIdentifier(folder))
                    .id(attempt)
            }
            PoolInk.rule.frame(height: 1)
            HStack(spacing: 7) {
                if !isHistory {
                    Button { showingInfo.toggle() } label: {
                        Image(systemName: "questionmark.circle").font(.system(size: 14)).frame(width: 26, height: 27)
                    }
                    .buttonStyle(PoolActionStyle())
                    .accessibilityLabel("图表说明")
                    .help("查看图表操作与统计范围")
                    .popover(isPresented: $showingInfo, arrowEdge: .top) { scopeInfo }
                }
                if volume.root.partial {
                    Label("仅统计已索引部分", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(PoolInk.warning)
                }
                Spacer(minLength: 2)
                Button {
                    lib.openVolume(volume, at: isHistory ? nil : path.last)
                } label: {
                    Label("浏览目录", systemImage: "folder").fixedSize().padding(.horizontal, 10).frame(height: 27)
                }
                .buttonStyle(PoolActionStyle(kind: .soft))
                .help("进入当前范围的目录浏览")
                Button {
                    lib.rescan(volume)
                } label: {
                    Label("同步", systemImage: "arrow.triangle.2.circlepath").padding(.horizontal, 9).frame(height: 27)
                }
                .buttonStyle(PoolActionStyle(kind: .neutral))
                .disabled(!mounted || !lib.canEditPool)
                .help(mounted ? "更新这份索引" : "连接原硬盘后即可同步")
            }
            .foregroundStyle(PoolInk.muted).padding(.horizontal, 17).frame(height: 44)
            .background(PoolInk.panel.opacity(0.50))
        }
        .font(.system(size: 12))
        .poolSurface()
    }

    private var scopeInfo: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(volume.displayName, systemImage: volume.isDevice ? "externaldrive" : "folder")
                .font(.headline).lineLimit(2).truncationMode(.middle)
            Text("\(volume.scope.title) · 索引深度 \(volume.depthText)").foregroundStyle(PoolInk.muted)
            Divider()
            Text(mode == .c2 ? "矩形面积表示占比。指针移入可看下一层的数据。" :
                 "环图从内向外逐层展开。指针移入扇区可预览子项。")
            Text("单击选中，双击或回车打开。↑ ↓ 切换同级项目，⌘↑ 返回上级目录。")
            if mode == .e2 {
                Text("← → 在各圈之间选择，右侧列表显示同级项目。点击圆心也能返回上级目录。")
            }
            Text("百分比以当前目录的已索引\(metric.title)为准。")
        }
        .font(.system(size: 12)).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
        .frame(width: 238, alignment: .leading).padding(16)
    }

    private func go(_ next: [Node]) {
        let target = next.last ?? volume.root
        guard target !== folder else { return }
        // 只多留上一个目录的两份有界汇总。父图上的子树不完整，不能当作下钻后的独立图表。
        let cached = previousResults.filter { $0.value.node === target }
        let returning = next.count < path.count
        selectedID = returning ? .item(path[next.count].id) : nil
        previousResults = returning ? [:] : results
        path = next
        results = cached
    }

    private func up() {
        if !path.isEmpty { go(Array(path.dropLast())) }
    }

    private var breadcrumbs: some View {
        HStack(spacing: 8) {
            let icon = volume.isDevice ? "externaldrive" : "folder"
            if path.isEmpty {
                Label(volume.scope.title, systemImage: icon)
                    .foregroundStyle(PoolInk.muted).help(volume.displayName)
            } else {
                Button(action: up) {
                    Image(systemName: "chevron.left").frame(width: 20, height: 22)
                }
                .keyboardShortcut(.upArrow, modifiers: .command)
                .help("返回上一级（⌘↑）").accessibilityLabel("返回上一级")
                Button { go([]) } label: {
                    Image(systemName: icon).frame(width: 22, height: 22)
                }
                .foregroundStyle(PoolInk.muted).help(volume.displayName)
                .accessibilityLabel("返回\(volume.displayName)")
            }
            if path.count > 2 {
                Menu {
                    ForEach(Array(path.dropLast(2).enumerated()), id: \.element.id) { index, dir in
                        Button(dir.name) { go(Array(path.prefix(index + 1))) }
                    }
                } label: { Image(systemName: "ellipsis") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }
            ForEach(Array(path.suffix(2))) { dir in
                Image(systemName: "chevron.right").font(.system(size: 9)).foregroundStyle(PoolInk.muted)
                if dir === folder {
                    Text(dir.name).fontWeight(.semibold)
                        .lineLimit(1).truncationMode(.middle).help(dir.name).layoutPriority(1)
                } else {
                    Button(dir.name) { go(dir.chainToRoot()) }
                        .foregroundStyle(PoolInk.muted)
                        .lineLimit(1).truncationMode(.middle).help(dir.name)
                }
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 13, weight: .medium)).buttonStyle(.plain)
    }

    @ViewBuilder private var analysis: some View {
        if let root, let focus = PoolChartFocus(root: root, selection: selectedID, rings: mode == .e2) {
            PoolChartPanel(root: root, title: title, metric: metric, rings: mode == .e2, focus: focus,
                           select: { selectedID = $0.id }, open: open, up: path.isEmpty ? nil : up,
                           browse: { lib.openVolume(volume, at: $0) })
        } else if root != nil {
            VStack(spacing: 10) {
                Image(systemName: "folder").font(.system(size: 30, weight: .light)).foregroundStyle(PoolInk.muted)
                Text(folder.childCount == 0 ? "此处没有已索引的子项" : metric == .bytes ? "没有可统计的文件大小" : "当前范围没有已索引的文件")
                    .font(.headline)
                if folder.partial || folder.truncated {
                    Text("已到索引边界或部分目录未读取，可在上方管理菜单中调整深度。").foregroundStyle(PoolInk.muted)
                } else if metric == .bytes && folder.childCount > 0 {
                    Button("按文件数查看") { metric = .files }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if failed {
            VStack(spacing: 10) {
                Text("暂时无法读取此目录的统计信息").foregroundStyle(.secondary)
                Button("重试") { attempt += 1 }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ProgressView("正在统计索引…").controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func open(_ slice: PoolSlice) {
        guard let node = slice.node else {
            let parent = slice.remainderParent
            lib.openVolume(volume, at: parent === volume.root ? nil : parent)
            return
        }
        if node.isFolder && node.childCount > 0 {
            go(node.chainToRoot())
        } else {
            lib.openVolume(volume, at: node)
        }
    }
}

struct PoolSelection {
    let select: (PoolSlice) -> Void
    let open: (PoolSlice) -> Void
}
