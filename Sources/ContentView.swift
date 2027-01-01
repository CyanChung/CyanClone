import SwiftUI
import Combine

struct ContentView: View {
    private static let connectionChanges = Publishers.MergeMany([
        NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification
    ].map { NSWorkspace.shared.notificationCenter.publisher(for: $0) } + [
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
    ]).debounce(for: .milliseconds(150), scheduler: RunLoop.main)

    @EnvironmentObject var lib: LibraryStore
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 200, ideal: 232, max: 300)
        } detail: {
            detail
        }
        .navigationSplitViewStyle(.balanced)
        // 强调色固定在星芒的青绿：点侧栏那个小 C 换彩蛋时，右上角工具栏不会跟着变色
        .tint(BrandVariant.accent)
        .frame(minWidth: 960, minHeight: 600)
        .disabled(lib.openingIndex)
        .onReceive(Self.connectionChanges) { _ in lib.refreshConnections() }
        .alert("要移除这份索引吗？", isPresented: Binding(
            get: { lib.removalRequest != nil },
            set: { if !$0 { lib.removalRequest = nil } }
        ), presenting: lib.removalRequest) { volume in
            Button("取消", role: .cancel) {}
            Button("移除索引", role: .destructive) {
                guard lib.canEditPool, lib.volumes.contains(where: { $0.id == volume.id && $0.root === volume.root }) else { return }
                lib.removeVolume(volume)
            }
        } message: { volume in
            Text("将从当前工作库移除「\(volume.displayName)」的目录索引和扫描历史。原盘上的文件会保留。\n\(volume.path)")
        }
        .onReceive(NotificationCenter.default.publisher(for: DiskSnapshot.readFailed)) { event in
            lib.errorMessage = "目录读取失败，请重新打开应用核对索引。\n" + (event.object as? String ?? "")
        }
        .alert("提示", isPresented: Binding(
            get: { lib.errorMessage != nil },
            set: { if !$0 { lib.errorMessage = nil } }
        )) {
            Button("好") { lib.errorMessage = nil }
        } message: {
            Text(lib.errorMessage ?? "")
        }
        .sheet(item: $lib.depthRequest) { request in
            ScanDepthSheet(volume: request.volume)
                .environmentObject(lib)
        }
        .sheet(isPresented: $lib.showingDriveSwitcher) {
            DriveSwitcher()
                .environmentObject(lib)
        }
    }

    private var detail: some View {
        VStack(spacing: 0) {
            ZStack {
                if lib.openingIndex {
                    ProgressView("正在打开工作库…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if lib.volumes.isEmpty {
                    EmptyStateView()
                } else if !lib.searchText.isEmpty {
                    SearchResultsView()
                } else if lib.screen == .pool {
                    PoolView()
                } else {
                    switch lib.viewMode {
                    case .list: FinderListView()
                    case .column: FinderColumnView()
                    case .icon: FinderIconView()
                    }
                }

                if let scan = lib.scanState {
                    ScanOverlay(state: scan)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let status = lib.backupStatus ?? lib.packageStatus {
                    HStack(spacing: 9) {
                        ProgressView().controlSize(.small)
                        Text(status).font(.callout)
                        Spacer()
                        if lib.backupStatus != nil {
                            Button("取消备份") { lib.cancelBackup() }
                                .disabled(lib.backupTask?.isCancelled == true)
                        }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 9)
                    .background(.regularMaterial)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .controlBackgroundColor))

            if !lib.volumes.isEmpty && lib.screen == .browser && lib.searchText.isEmpty {
                Divider()
                PathBarView()
            }
        }
        .navigationTitle(lib.searchText.isEmpty ? lib.currentTitle : "搜索")
        .navigationSubtitle(lib.searchText.isEmpty ? lib.currentSubtitle : "\(lib.searchScopeTitle) · 名称匹配")
        .searchable(text: $lib.searchText, placement: .toolbar, prompt: "搜索名称")
        // 简介属于目录选区。搜索时收起，避免跨盘查找时显示之前选中的文件。
        .inspector(isPresented: Binding(
            get: { lib.searchText.isEmpty && lib.inspectorVisible },
            set: { if lib.searchText.isEmpty { lib.inspectorVisible = $0 } }
        )) {
            InspectorView()
                .inspectorColumnWidth(min: 240, ideal: 268, max: 360)
        }
        .toolbar { toolbarContent }
        // macOS 可能保留已从工具栏移除的按钮的快捷键。在内容树中按当前页面注册，
        // 避免搜索翻页时触发背后的目录导航。
        .background {
            if lib.screen == .browser && lib.searchText.isEmpty {
                HStack {
                    Button("后退") {
                        if lib.searchText.isEmpty && lib.screen == .browser { lib.goBack() }
                    }
                    .disabled(!lib.canGoBack)
                    .keyboardShortcut("[", modifiers: .command)
                    Button("前进") {
                        if lib.searchText.isEmpty && lib.screen == .browser { lib.goForward() }
                    }
                    .disabled(!lib.canGoForward)
                    .keyboardShortcut("]", modifiers: .command)
                }
                .frame(width: 0, height: 0).opacity(0).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            if lib.screen == .browser {
                Button {
                    lib.showPool()
                } label: {
                    Image(systemName: "circle.grid.2x2")
                }
                .help("回到硬盘池")
            }

            // 搜索时由翻页按钮接管 ⌘[ / ⌘]，不改变底下的浏览目录和前进历史。
            if lib.screen == .browser && lib.searchText.isEmpty {
                Button {
                    lib.goBack()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left")
                        if lib.canReturnToSearch { Image(systemName: "magnifyingglass") }
                    }
                }
                .disabled(!lib.canGoBack)
                .accessibilityLabel(lib.canReturnToSearch ? "返回搜索结果" : "后退")
                .help(lib.canReturnToSearch ? "返回搜索结果（⌘[）" : "后退（⌘[）")

                Button {
                    lib.goForward()
                } label: {
                    Image(systemName: "chevron.right")
                }
                .disabled(!lib.canGoForward)
                .help("前进（⌘]）")
            }
        }

        ToolbarItemGroup(placement: .primaryAction) {
            ExportMenu()

            AddDriveMenu()
                .disabled(lib.backupStatus != nil)

            if lib.screen == .browser && lib.searchText.isEmpty {
                SortMenu()

                Picker("视图", selection: $lib.viewMode) {
                    ForEach(ViewMode.allCases) { mode in
                        Image(systemName: mode.symbol)
                            .help(mode.title)
                            .tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 116)

                Button {
                    lib.inspectorVisible.toggle()
                } label: {
                    Image(systemName: "info.circle")
                }
                .help("显示 / 隐藏简介")
            }
        }
    }
}

// MARK: - 导出 / 导入

struct ExportMenu: View {
    @EnvironmentObject var lib: LibraryStore

    var body: some View {
        Menu {
            Button {
                lib.exportCurrentResults()
            } label: {
                Label(lib.searchText.isEmpty ? "导出当前结果…" : "导出本页搜索结果…", systemImage: "tablecells")
            }
            .keyboardShortcut("e", modifiers: [.command, .shift])
            .disabled(lib.volumes.isEmpty)

            Divider()

            Button {
                lib.exportLibraryPackage()
            } label: {
                Label("导出数据文件（.cyan）…", systemImage: "shippingbox")
            }
            .disabled(lib.volumes.isEmpty || lib.packageStatus != nil || lib.backupStatus != nil)

            Button {
                lib.promptImportPackage()
            } label: {
                Label("导入数据文件…", systemImage: "square.and.arrow.down")
            }
            .keyboardShortcut("i", modifiers: [.command, .shift])
            .disabled(lib.packageStatus != nil || lib.backupStatus != nil)

            Divider()
            Button {
                lib.chooseBackupDestination()
            } label: {
                Label("备份工作库（含扫描历史）…", systemImage:"externaldrive.badge.timemachine")
            }
            .disabled(lib.backupSource == nil)
        } label: {
            Label("导出", systemImage: "square.and.arrow.up")
        }
        .help("导出当前清单（Excel / CSV / JSON…），或打包整个索引库")
    }
}

// MARK: - 添加硬盘 + 扫描深度

struct AddDriveMenu: View {
    @EnvironmentObject var lib: LibraryStore

    var body: some View {
        Menu {
            Button {
                lib.chooseVolumesToScan()
            } label: {
                Label("添加硬盘…", systemImage: "plus")
            }
            .keyboardShortcut("o", modifiers: .command)

            Divider()

            Menu {
                ForEach(1...8, id: \.self) { depth in
                    Button {
                        lib.defaultDepth = depth
                    } label: {
                        if depth == lib.defaultDepth {
                            Label("\(depth) 级", systemImage: "checkmark")
                        } else {
                            Text("\(depth) 级")
                        }
                    }
                }
            } label: {
                Text("默认扫描深度：\(lib.defaultDepth) 级")
            }
        } label: {
            Label("添加硬盘", systemImage: "plus")
        }
        .help("扫描新硬盘，可选索引深度 1–8 级")
    }
}

// MARK: - 排序菜单

struct SortMenu: View {
    @EnvironmentObject var lib: LibraryStore

    var body: some View {
        Menu {
            ForEach(SortKey.allCases) { key in
                Button {
                    lib.setSort(key)
                } label: {
                    if lib.sortKey == key {
                        Label("\(key.title)（\(lib.sortAscending ? "升序" : "降序")）", systemImage: "checkmark")
                    } else {
                        Text(key.title)
                    }
                }
            }
            Divider()
            Toggle("显示隐藏项目", isOn: $lib.showHidden)
        } label: {
            Label("排序", systemImage: "arrow.up.arrow.down")
        }
        .help("排序与显示")
    }
}

// MARK: - 底部路径栏

struct PathBarView: View {
    @EnvironmentObject var lib: LibraryStore

    private struct Crumb: Identifiable {
        let id: String
        let name: String
        let icon: NSImage?
        let target: [Node]?      // nil 表示这一项不能点（比如选中的是文件）
    }

    /// 面包屑跟随"当前选中层级"：分栏视图里选中的文件夹也算
    private var visibleChain: [Node] {
        lib.viewMode == .column ? lib.path + lib.columnChain : lib.path
    }

    private var crumbs: [Crumb] {
        guard let volume = lib.selectedVolume else { return [] }
        var items: [Crumb] = [
            Crumb(id: "vol-\(volume.id)",
                  name: volume.displayName,
                  icon: IconProvider.shared.sidebarImage(for: volume),
                  target: [])
        ]
        let nodes = visibleChain
        for (index, node) in nodes.enumerated() {
            items.append(Crumb(id: node.id.uuidString,
                               name: node.name,
                               icon: IconProvider.shared.icon(for: node),
                               target: node.isFolder ? Array(nodes.prefix(index + 1)) : nil))
        }
        return items
    }

    var body: some View {
        HStack(spacing: 4) {
            let items = crumbs
            ForEach(Array(items.enumerated()), id: \.element.id) { index, crumb in
                if index > 0 {
                    Image(systemName: "chevron.compact.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                Button {
                    if let target = crumb.target { lib.go(to: target) }
                } label: {
                    HStack(spacing: 4) {
                        if let icon = crumb.icon {
                            Image(nsImage: icon)
                                .resizable()
                                .frame(width: 14, height: 14)
                        }
                        Text(crumb.name)
                            .font(.system(size: 11))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(crumb.target == nil)
                .layoutPriority(index == items.count - 1 ? 2 : 1)
                .help(crumb.name)
            }

            Spacer(minLength: 8)

            if lib.isSortingDirectory {
                ProgressView().controlSize(.mini)
                Text("正在排序…").font(.caption).foregroundStyle(.secondary)
            }
            Text(itemSummary)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .frame(height: 26)
        .background(.bar)
    }

    private var itemSummary: String {
        let folder: Node?
        if lib.viewMode == .column, let last = visibleChain.last, last.isFolder {
            folder = last
        } else {
            folder = lib.currentFolder
        }
        guard let folder else { return "" }
        let total = lib.browserChildren(of: folder).count
        // 多选时像 Finder 一样报「已选 N 项（合计 X）」
        if lib.hasMultiSelection {
            let sum = lib.selectionDetails
            let size = sum.pending ? (sum.bytes > 0 ? "≥ \(Fmt.bytes(sum.bytes))" : "计算中…") : Fmt.bytes(sum.bytes)
            return "已选 \(Fmt.count(lib.selectedNodes.count)) 项，\(Fmt.count(total)) 个项目 · 合计 \(size)"
        }
        return "\(Fmt.count(total)) 个项目"
    }
}

// MARK: - 空状态

struct EmptyStateView: View {
    @EnvironmentObject var lib: LibraryStore

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "externaldrive.badge.plus")
                .font(.system(size: 54, weight: .light))
                .foregroundStyle(.tertiary)

            VStack(spacing: 6) {
                Text("把硬盘的目录收进来")
                    .font(.system(size: 19, weight: .semibold))
                Text("只记录目录层级和文件名，不复制任何文件；索引深度 \(lib.defaultDepth) 级。之后不插硬盘也能翻。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 500)
            }

            Button {
                lib.chooseVolumesToScan()
            } label: {
                Text("选择硬盘开始扫描…")
                    .padding(.horizontal, 6)
            }
            .controlSize(.large)
            .keyboardShortcut("o", modifiers: .command)

            let detected = lib.mountedUnindexed
            if !detected.isEmpty {
                VStack(spacing: 6) {
                    Text("检测到这些硬盘还没建立索引")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 10) {
                        ForEach(detected, id: \.url.path) { item in
                            Button {
                                lib.startScan(url: item.url)
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "externaldrive")
                                    Text(item.name)
                                }
                                .font(.system(size: 12))
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
                .padding(.top, 4)
            }
        }
        .padding(40)
    }
}

// MARK: - 扫描进度

struct ScanOverlay: View {
    let state: LibraryStore.ScanState

    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.large)
            Text(state.saving ? "正在保存「\(state.name)」的索引" : "正在扫描「\(state.name)」")
                .font(.system(size: 13, weight: .medium))
            Text("已读取 \(Fmt.count(state.scanned)) 个项目")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(28)
        .frame(width: 260)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08))
        )
        .shadow(color: .black.opacity(0.25), radius: 24, y: 10)
    }
}

// MARK: - 搜索结果

struct SearchResultsView: View {
    @EnvironmentObject var lib: LibraryStore
    @State private var selected: LibraryStore.SearchHit.ResultID?
    @FocusState private var resultsFocused: Bool
    @State private var response: (request: LibraryStore.SearchRequest, hits: [LibraryStore.SearchHit])?
    @State private var turn: PageTurn?

    // 只记相邻页之间的选中位置，不额外保留搜索结果或目录节点。
    private struct PageTurn {
        let from: LibraryStore.SearchRequest
        let to: LibraryStore.SearchRequest
        let leaving: LibraryStore.SearchHit.ResultID?
        let resuming: LibraryStore.SearchHit.ResultID?
    }

    private func changePage(from request: LibraryStore.SearchRequest, forward: Bool) {
        guard request == lib.currentSearchRequest else { return }
        if forward { lib.nextSearchPage() } else { lib.previousSearchPage() }
        let destination = lib.currentSearchRequest
        guard destination != request else { return }
        let resume = turn?.from == destination ? turn?.leaving : nil
        turn = PageTurn(from: request, to: destination, leaving: selected, resuming: resume)
    }

    private var searchScopeBinding: Binding<LibraryStore.SearchScope> {
        Binding(
            get: { lib.searchScope },
            set: { lib.searchScopeOverride = $0 }
        )
    }

    var body: some View {
        let request = lib.currentSearchRequest
        let results = response?.request == request ? response?.hits : lib.cachedHits(for: request)
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if let results {
                    let offset = (request.page - 1) * LibraryStore.searchResultLimit
                    Text(lib.hasNextSearchPage || request.page > 1
                         ? "第 \(Fmt.count(offset + 1))–\(Fmt.count(offset + results.count)) 项"
                         : "\(Fmt.count(results.count)) 项")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Picker("筛选类型", selection:$lib.searchKind) {
                    ForEach(SearchKind.allCases, id:\.self) { kind in
                        Text(kind.rawValue).tag(kind)
                    }
                }
                .labelsHidden().controlSize(.small)
                .frame(width: 100)
                .help("按文件夹或文件类型筛选，媒体和工程按扩展名识别")

                Picker("搜索范围", selection: searchScopeBinding) {
                    Text("当前硬盘").tag(LibraryStore.SearchScope.current)
                    Text("全部硬盘").tag(LibraryStore.SearchScope.all)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 150)
                .help(lib.searchScope == .current
                      ? "只搜索「\(lib.searchScopeTitle)」里已索引的内容"
                      : "搜索所有已索引硬盘")
            }
            .padding(.horizontal, 14)
            .frame(height: 34)
            .background(Color.primary.opacity(0.04))

            if let results, !results.isEmpty {
                resultList(results, request: request).id(request)
                if request.page > 1 || lib.hasNextSearchPage {
                    Divider()
                    HStack(spacing:12) {
                        Text("每页最多 \(LibraryStore.searchResultLimit) 项")
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("上一页", systemImage:"chevron.left") { changePage(from: request, forward: false) }
                            .disabled(request.page == 1)
                            .keyboardShortcut("[", modifiers: .command)
                            .help("上一页（⌘[）")
                        Text("第 \(request.page) 页").font(.callout.monospacedDigit())
                        Button("下一页", systemImage:"chevron.right") { changePage(from: request, forward: true) }
                            .disabled(!lib.hasNextSearchPage)
                            .keyboardShortcut("]", modifiers: .command)
                            .help("下一页（⌘]）")
                    }
                    .controlSize(.small)
                    .padding(.horizontal,14).frame(height:36)
                    .background(.bar)
                }
            } else if results != nil || request.query.isEmpty {
                VStack(spacing: 8) {
                    Text("没有匹配的项目")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                    Text(lib.searchScope == .all
                         ? "已搜索全部硬盘，各硬盘只包含已索引的目录层级"
                         : "搜索范围：\(lib.searchScopeTitle)，限已索引的 \(lib.selectedVolume?.maxDepth ?? 3) 级目录")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                    if lib.searchKind != .all {
                        Button("查看全部类型") { lib.searchKind = .all }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                if let failure = lib.searchFailure {
                    Text(failure).foregroundStyle(.secondary)
                } else {
                    ProgressView("正在搜索…")
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .task(id: request, priority: .utility) {
            guard !Task.isCancelled, request == lib.currentSearchRequest else { return }
            if turn?.to != request { turn = nil }
            response = nil
            guard lib.cachedHits(for: request) == nil else { return }
            // 只有输入关键字时需要防抖，明确翻页时立即续查。
            guard let hits = await lib.searchInteractively(request, debounce: turn == nil),
                  !Task.isCancelled else { return }
            response = (request, hits)
        }
    }

    private func resultList(_ hits: [LibraryStore.SearchHit], request: LibraryStore.SearchRequest) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(hits, id:\.resultID) { hit in
                        SearchResultRow(hit:hit, isSelected:selected == hit.resultID)
                            .onTapGesture {
                                selected = hit.resultID
                                resultsFocused = true
                            }
                            .simultaneousGesture(TapGesture(count:2).onEnded { lib.jump(to:hit) })
                            .help(hit.fullPath)
                            .contextMenu {
                                Button("前往所在位置") { lib.jump(to:hit) }
                                Button("在 Finder 中显示") { lib.revealInFinder(hit) }
                                Divider()
                                Button("复制名称") { lib.copyName(hit.node) }
                                Button("复制完整路径") { lib.copyPathText(hit.fullPath) }
                            }
                    }
                }
            }
            .focusable()
            .focusEffectDisabled()
            .focused($resultsFocused)
            .task {
                // 只由这一页初始化选中态，避免外层查询任务晚启动时清掉刚恢复的高亮。
                guard !Task.isCancelled, request == lib.currentSearchRequest else { return }
                selected = lib.takeRestoredSearchResult(for: request)
                if selected == nil, let turn, turn.to == request {
                    if let id = turn.resuming, hits.contains(where: { $0.resultID == id }) {
                        selected = id
                    } else {
                        selected = (turn.from.page < request.page ? hits.first : hits.last)?.resultID
                    }
                }
                guard let id = selected else { return }
                await Task.yield()
                guard !Task.isCancelled, selected == id, request == lib.currentSearchRequest else { return }
                resultsFocused = true
                proxy.scrollTo(id, anchor: .center)
            }
            .onKeyPress(keys:[.upArrow,.downArrow], phases:[.down,.repeat]) { key in
                guard key.modifiers.isDisjoint(with: [.command, .option, .control, .shift]) else { return .ignored }
                let down = key.key == .downArrow
                let current = hits.firstIndex(where: { $0.resultID == selected }) ?? (down ? -1 : hits.count)
                let index = max(0, min(hits.count - 1, current + (down ? 1 : -1)))
                selected = hits[index].resultID
                proxy.scrollTo(hits[index].resultID)
                return .handled
            }
            .onKeyPress(.return) {
                guard let hit = hits.first(where: { $0.resultID == selected }) else { return .ignored }
                lib.jump(to:hit)
                return .handled
            }
        }
    }
}

struct SearchResultRow: View {
    let hit: LibraryStore.SearchHit
    let isSelected: Bool
    @State private var hovered = false

    var body: some View {
        let location = hit.displayPath
        let detail = isSelected ? Color.white.opacity(0.9) : Color.secondary
        HStack(spacing: 8) {
            Image(nsImage: IconProvider.shared.icon(for: hit.node))
                .resizable()
                .frame(width: 16, height: 16)
            Text(hit.node.name)
                .font(.system(size: 13))
                .lineLimit(1)
                .truncationMode(.middle)
            if !location.isEmpty {
                Text(location)
                    .font(.system(size: 11))
                    .foregroundStyle(detail)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Text(Fmt.size(hit.node))
                .font(.system(size: 11))
                .foregroundStyle(detail)
                .monospacedDigit()
                .fixedSize()
        }
        .padding(.horizontal, 14)
        .frame(height: 26)
        .background {
            if isSelected || hovered {
                RoundedRectangle(cornerRadius: isSelected ? 8 : 5, style: .continuous)
                    .fill(isSelected ? Color(nsColor: .selectedContentBackgroundColor) : Color.primary.opacity(0.055))
                    .padding(.horizontal, 4)
            }
        }
        .foregroundStyle(isSelected ? Color.white : Color.primary)
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
