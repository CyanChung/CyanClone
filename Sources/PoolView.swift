import SwiftUI
import AppKit

enum PoolDashboardMode: String, CaseIterable {
    case cards = "硬盘概览", c2 = "空间地图", e2 = "层级环图", h = "扫描变化"

    var symbol: String {
        switch self {
        case .cards: return "square.grid.2x2"
        case .c2: return "rectangle.split.3x3"
        case .e2: return "chart.pie"
        case .h: return "chart.xyaxis.line"
        }
    }
}

enum PoolLayout: String, CaseIterable {
    case cards = "卡片", list = "列表", bubbles = "气泡"

    var symbol: String {
        switch self {
        case .cards: return "square.grid.2x2"
        case .list: return "list.bullet"
        case .bubbles: return "circle.grid.3x3"
        }
    }
}

struct PoolView: View {
    @EnvironmentObject private var lib: LibraryStore
    @AppStorage("PoolOverviewLayout") private var layout = PoolLayout.cards
    @AppStorage("PoolShowsRanking") private var showRanking = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var filter: PoolFilter { lib.poolFilter }
    @State private var mode = PoolDashboardMode.cards
    @State private var inspectedID: Volume.ID?
    @Namespace private var tabs

    var body: some View {
        let inventory = lib.poolInventory
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                ForEach(PoolDashboardMode.allCases, id: \.self) { option in
                    tab(option, inventory)
                }
                Spacer(minLength: 0)
                Button { lib.syncAll() } label: {
                    Label("全部同步", systemImage: "arrow.triangle.2.circlepath")
                        .padding(.horizontal, 10).frame(height: 29)
                }
                .buttonStyle(PoolActionStyle(kind:.neutral))
                .disabled(!lib.canEditPool || inventory.count(.online) == 0)
                .help("按各自的范围和深度更新所有在线索引，包含筛选范围外的硬盘。旧索引请先单独同步确认来源。")
                Button { lib.chooseVolumesToScan() } label: {
                    Label("添加", systemImage: "plus")
                        .padding(.horizontal, 12).frame(height: 29)
                }
                .buttonStyle(PoolActionStyle(kind:.filled))
                .disabled(!lib.canEditPool)
                .help("添加硬盘或文件夹")
            }
            .font(.system(size: 12.5, weight:.medium))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 20)
            .background(PoolInk.surface)
            PoolInk.rule.frame(height: 1)
            if mode == .cards || inventory.visible.isEmpty {
                GeometryReader { geometry in
                    overview(inventory, width: geometry.size.width)
                }
            } else if let source = inspected(inventory) {
                sourcePicker(source, inventory.visible)
                ScrollView {
                    PoolDashboard(volume: source.volume, mode: mode)
                        .id(ObjectIdentifier(source.volume.root))
                        .padding(.horizontal, 20).padding(.bottom, 18)
                }
            }
        }
        .background(PoolInk.canvas)
        .onChange(of: inventory.visible.map(\.id)) { _, ids in
            if let inspectedID, !ids.contains(inspectedID) {
                self.inspectedID = nil
                mode = .cards
            }
        }
    }

    private func inspected(_ pool: PoolInventory) -> PoolSource? {
        let candidates = pool.visible
        return candidates.first { $0.id == inspectedID } ??
               candidates.first { $0.id == lib.selectedVolumeID } ?? candidates.first
    }

    private func tab(_ option: PoolDashboardMode, _ pool: PoolInventory) -> some View {
        let selected = option == mode
        return Button {
            if mode == .cards { inspectedID = inspected(pool)?.id }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) { mode = option }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: option.symbol)
                    .foregroundStyle(selected ? PoolInk.focus : .secondary)
                Text(option.rawValue)
            }
            .font(.system(size: 13, weight: selected ? .semibold : .regular))
            .foregroundStyle(selected ? PoolInk.focus : PoolInk.muted)
            .padding(.horizontal, 5)
            .frame(height: 51)
            .contentShape(Rectangle())
            .overlay(alignment: .bottom) {
                if selected {
                    Capsule().fill(PoolInk.accent).frame(height: 2.5)
                        .matchedGeometryEffect(id: "tab", in: tabs)
                }
            }
        }
        .fixedSize().buttonStyle(.plain)
        .disabled(option != .cards && pool.visible.isEmpty)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func filters(_ pool: PoolInventory) -> some View {
        HStack(spacing: 4) {
            ForEach(PoolFilter.allCases, id: \.self) { option in
                let count = pool.count(option)
                if option != .lowSpace || count > 0 || filter == option {
                    Button { lib.poolFilter = option } label: {
                        HStack(spacing: 5) {
                            if option == .lowSpace {
                                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(PoolInk.warning)
                            }
                            Text(option.rawValue)
                            Text(Fmt.count(count)).monospacedDigit()
                                .font(.system(size: 11.5, weight: .medium, design: .rounded))
                                .foregroundStyle(filter == option ? PoolInk.focus : PoolInk.secondary)
                        }
                        .font(.system(size: 12, weight: filter == option ? .semibold : .regular))
                        .foregroundStyle(filter == option ? PoolInk.focus : PoolInk.muted)
                        .padding(.horizontal, 10).frame(height: 27)
                        .background(Capsule().fill(PoolInk.accent.opacity(filter == option ? 0.12 : 0)))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(filter == option ? .isSelected : [])
                    .help(option == .lowSpace ? "上次扫描时剩余空间不超过 10% 的整盘索引" : "查看\(option.rawValue)索引")
                }
            }
        }
    }

    private func controls(_ pool: PoolInventory) -> some View {
        HStack(spacing: 5) {
            ViewThatFits(in:.horizontal) {
                filters(pool).fixedSize()
                Menu {
                    Picker("筛选", selection:$lib.poolFilter) {
                        ForEach(PoolFilter.allCases,id:\.self) { item in
                            Text("\(item.rawValue)  \(pool.count(item))").tag(item)
                        }
                    }.pickerStyle(.inline)
                } label: {
                    Label("\(filter.rawValue)  \(pool.visible.count)", systemImage:"line.3.horizontal.decrease.circle")
                }.menuStyle(.borderlessButton).fixedSize()
            }
            Spacer(minLength: 5)
            Menu {
                Picker("排序", selection: $lib.poolOrder) {
                    ForEach(PoolOrder.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.inline)
                if layout == .cards {
                    Divider()
                    Toggle("在所有卡片显示排行", isOn: $showRanking)
                }
            } label: {
                Label(lib.poolOrder.rawValue, systemImage: "arrow.up.arrow.down")
            }
            .menuStyle(.borderlessButton).fixedSize().tint(PoolInk.muted).help("调整概览的排序方式")
            Divider().frame(height: 15).padding(.horizontal, 7)
            Picker("概览布局", selection: $layout) {
                ForEach(PoolLayout.allCases, id: \.self) { style in
                    Image(systemName: style.symbol).accessibilityLabel(style.rawValue).help(style.rawValue).tag(style)
                }
            }
            .labelsHidden().pickerStyle(.segmented).frame(width: 106)
        }
        .lineLimit(1).frame(height: 54).background(PoolInk.canvas)
    }

    private func overview(_ pool: PoolInventory, width: CGFloat) -> some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                    if !pool.visible.isEmpty {
                        PoolSummary(inventory: pool).padding(.top, 16)
                            .id("pool-start")
                    }
                    Section {
                        if pool.visible.isEmpty {
                            ContentUnavailableView {
                                Label("没有符合条件的索引", systemImage: "externaldrive")
                            } description: {
                                Text(filter == .online ? "连接原硬盘即可同步，离线时也可以浏览已保存的目录。" : "切换筛选条件查看更多硬盘。")
                            } actions: {
                                Button("显示全部") { lib.poolFilter = .all }
                            }.frame(minHeight: 300)
                        } else if layout == .list {
                            PoolList(sources: pool.visible, showScan: width >= 824, inspect: inspect)
                        } else {
                            let count = min(pool.visible.count, max(1, Int((width - 24) / 298)))
                            let columns = Array(repeating: GridItem(.flexible(minimum: 0),spacing: 16),count: count)
                            LazyVGrid(columns: columns, spacing: 16) {
                                ForEach(pool.visible) { source in
                                    DriveCard(source: source, layout: layout, showRanking: showRanking,
                                              wide: count == 1 && width >= 660) {
                                        inspect(source)
                                    }
                                    .id(source.id)
                                }
                            }
                        }
                    } header: {
                        controls(pool)
                    }
                }
                .padding(.horizontal, 20).padding(.bottom, 20)
            }
            .onAppear {
                if let id = inspectedID ?? lib.lastPoolVolumeID, pool.visible.contains(where: { $0.id == id }) {
                    inspectedID = id
                    reader.scrollTo(id)
                }
                lib.lastPoolVolumeID = nil
            }
            .onChange(of: filter) { inspectedID = nil; reader.scrollTo("pool-start", anchor: .top) }
            .onChange(of: lib.poolOrder) { reader.scrollTo("pool-start", anchor: .top) }
        }
    }

    private func inspect(_ source: PoolSource) {
        inspectedID = source.id
        mode = .c2
    }

    private func sourcePicker(_ source: PoolSource, _ sources: [PoolSource]) -> some View {
        let index = sources.firstIndex { $0.id == source.id } ?? 0
        let volume = source.volume
        return HStack(spacing: 10) {
            Menu {
                ForEach(sources) { disk in
                    Button { inspectedID = disk.id } label: {
                        if disk.id == source.id {
                            Label(disk.volume.displayName, systemImage: "checkmark")
                        } else {
                            Text(disk.volume.displayName)
                        }
                        Text(disk.volume.path)
                    }
                }
            } label: {
                Label(volume.displayName, systemImage: volume.isDevice ? "externaldrive" : "folder")
                    .lineLimit(1).truncationMode(.middle)
            }
            .frame(maxWidth: 225, alignment: .leading).fixedSize(horizontal: true, vertical: false)
            .accessibilityLabel("切换分析对象").help(volume.path)
            if sources.count > 1 {
                HStack(spacing: 0) {
                    Button { inspectedID = sources[index - 1].id } label: {
                        Image(systemName: "chevron.left").frame(width: 25, height: 24).contentShape(Rectangle())
                    }.disabled(index == 0).help("上一个索引")
                    Text("\(index + 1) / \(sources.count)").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    Button { inspectedID = sources[index + 1].id } label: {
                        Image(systemName: "chevron.right").frame(width: 25, height: 24).contentShape(Rectangle())
                    }.disabled(index + 1 >= sources.count).help("下一个索引")
                }.buttonStyle(PoolActionStyle())
                    .padding(.horizontal, 2).padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: 8).fill(PoolInk.surface))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(PoolInk.rule))
            }
            if filter != .all {
                Text(filter.rawValue).font(.caption).foregroundStyle(PoolInk.focus).fixedSize()
            }
            Spacer(minLength: 0)
            PoolStatus(source: source)
            PoolDetailsButton(source: source, layout: .list)
            DriveMenu(source: source)
        }.frame(height: 52).padding(.horizontal, 20)
    }
}

extension LibraryStore {
    var canEditPool: Bool {
        scanState == nil && packageStatus == nil && backupStatus == nil && !indexNeedsRecovery && !openingIndex
    }
}

struct PoolStatus: View {
    let source: PoolSource

    var body: some View {
        let ink = source.online ? PoolInk.online : PoolInk.secondary
        HStack(spacing: 4) {
            if source.online {
                Circle().fill(Color(poolRGB:0x18B57E)).frame(width:6,height:6)
            } else {
                Circle().strokeBorder(ink,lineWidth:1.2).frame(width:6,height:6)
            }
            Text(source.online ? "在线" : "离线").font(.system(size: 11, weight: .medium))
        }
        .foregroundStyle(ink)
        .fixedSize()
        .help(source.online ? "可以更新索引" : "仍可浏览和搜索上次扫描的目录，连接原硬盘后可同步")
    }
}

struct DriveMenu: View {
    let source: PoolSource

    var body: some View {
        Menu {
            DriveActions(source: source)
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 14,weight:.semibold)).frame(width: 21, height: 26).contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().tint(PoolInk.muted)
        .accessibilityLabel("管理\(source.volume.displayName)")
        .help("重命名、调整索引深度与扫描范围等")
    }
}

struct DriveActions: View {
    let source: PoolSource
    @EnvironmentObject private var lib: LibraryStore
    private var volume: Volume { source.volume }

    var body: some View {
        Button("浏览目录") { lib.openVolume(volume) }
        Button("在 Finder 中显示") { lib.revealVolumeInFinder(volume) }.disabled(!source.online)
        Button("复制路径") { lib.copyPathText(volume.path) }
        Divider()
        Group {
            Button("同步（\(volume.depthText)）") { lib.rescan(volume) }.disabled(!source.online)
            Button("更改索引深度…") { lib.promptScanDepth(for: volume) }.disabled(!source.online)
            if volume.isDevice {
                Button("改为扫描盘内文件夹…") { pickFolder() }.disabled(!source.online)
            } else {
                Button("扩大到整块硬盘…") {
                    do {
                        guard let host = try URL(fileURLWithPath: volume.path).resourceValues(forKeys: [.volumeURLKey]).volume
                        else { throw CocoaError(.fileNoSuchFile) }
                        lib.rescan(volume, depth: volume.maxDepth, at: host)
                    } catch {
                        lib.errorMessage = "无法读取所在硬盘，请检查连接和访问权限。"
                    }
                }.disabled(!source.online)
                Button("更换扫描位置…") { pickFolder() }
            }
            Divider()
            Button("重命名显示名称…") { lib.promptRename(volume) }
            if volume.hasCustomName {
                Button("恢复原名「\(volume.name)」") { lib.renameVolume(volume, to: "") }
            }
            Divider()
            Button("移除索引…", role: .destructive) { lib.removalRequest = volume }
        }
        .disabled(!lib.canEditPool)
    }

    private func pickFolder() {
        let panel = NSOpenPanel()
        panel.title = "选择要索引的文件夹"
        panel.message = "会用这个位置替换「\(volume.displayName)」的索引，深度 \(volume.depthText)。"
        panel.prompt = "开始扫描"
        if source.online { panel.directoryURL = URL(fileURLWithPath: volume.path) }
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            lib.rescan(volume, depth: volume.maxDepth, at: url)
        }
    }
}
