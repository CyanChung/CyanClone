import Foundation
import AppKit
import SwiftUI

/// 盘档案和扫描历史由目录库管理，各盘目录从已发布的只读快照按需读取。
@MainActor
final class LibraryStore: ObservableObject {

    /// 新盘 / 新文件夹的默认索引深度（设置里改过则以设置为准）
    static let defaultScanDepth = 5

    @Published private(set) var volumes: [Volume] = []
    private var historyByVolume: [Volume.ID: [ScanHistoryEntry]] = [:]
    @Published var selectedVolumeID: Volume.ID? {
        didSet {
            if oldValue != selectedVolumeID {
                resetSearchPages()
                // 此时 path 仍可能指向前一块盘。先取消旧测量，等目标目录安装后再按新盘路径实测。
                measureChildren(of: path.isEmpty ? selectedVolume?.root : nil)
            }
        }
    }
    @Published var path: [Node] = [] {            // 从一级目录到当前目录
        didSet {
            if oldValue.last !== path.last { measureChildren(of: currentFolder) }
        }
    }
    /// 选中项（按点击顺序；最后一个 = 主选中项，回车打开 / 右键菜单 / 简介都用它）
    @Published private(set) var selectedNodes: [Node] = []
    private var selectedIDs: Set<Node.ID> = []
    private(set) var selectionRevision = 0
    /// ⇧ 连选的锚点
    private var rangeAnchor: Node?

    var selectedNodeID: Node.ID? { selectedNodes.last?.id }
    var hasMultiSelection: Bool { selectedNodes.count > 1 }

    func isSelected(_ id: Node.ID) -> Bool {
        selectedIDs.contains(id)
    }

    private func updateSelection(_ nodes: [Node], ids: Set<Node.ID>? = nil) {
        selectedIDs = ids ?? Set(nodes.lazy.map(\.id))
        cachedSelectionDetails = nil
        selectionRevision &+= 1
        selectedNodes = nodes
    }

    func clearSelection() {
        if !selectedNodes.isEmpty { updateSelection([]) }
        rangeAnchor = nil
    }

    func selectOnly(_ node: Node?) {
        if selectedNodes.count > 1 || selectedNodes.first !== node {
            updateSelection(node.map { [$0] } ?? [])
        }
        rangeAnchor = node
    }

    /// 框选（橡皮筋）：直接把选区替换成命中的那批（⌘ 时由调用方合并）
    func replaceSelection(_ nodes: [Node]) {
        guard !nodes.isEmpty else { clearSelection(); return }
        let ids = Set(nodes.lazy.map(\.id))
        // 反向框选同一批条目时，键盘起点仍要跟随松开鼠标的那一行。
        guard nodes.count != selectedNodes.count || ids != selectedIDs
                || nodes.last !== selectedNodes.last || nodes.first !== rangeAnchor else { return }
        updateSelection(nodes, ids: ids)
        rangeAnchor = nodes.first
    }

    /// 列表 / 分栏 / 图标里的点击选择：
    /// 普通点 = 单选；⌘ 点 = 增减一项；⇧ 点 = 从锚点连选一段
    func pick<C: RandomAccessCollection>(_ node: Node, in order: C, additive: Bool, range: Bool)
        where C.Element == Node, C.Index == Int {
        func position(_ item: Node) -> Int? {
            if let paged = order as? BrowserNodes { return paged.index(of:item) }
            return order.firstIndex(where: { $0.id == item.id })
        }
        if range {
            // 有锚点就从锚点连到这一项；没有锚点（本次第一下）就和 Finder 一样从头连到这儿
            if let anchor = rangeAnchor,
               let a = position(anchor), let b = position(node) {
                updateSelection(Array(order[min(a, b)...max(a, b)]))
                return
            }
            if let b = position(node) {
                updateSelection(Array(order[...b]))
                rangeAnchor = node
                return
            }
        }
        if additive {
            var nodes = selectedNodes
            var ids = selectedIDs
            if ids.insert(node.id).inserted {
                nodes.append(node)
            } else {
                ids.remove(node.id)
                nodes.removeAll { $0.id == node.id }
            }
            updateSelection(nodes, ids: ids)
            rangeAnchor = node
            return
        }
        selectOnly(node)
    }
    @Published var viewMode: ViewMode = ViewMode(rawValue: UserDefaults.standard.string(forKey: "ViewMode") ?? "") ?? .column {
        didSet { UserDefaults.standard.set(viewMode.rawValue, forKey: "ViewMode") }
    }
    @Published var sortKey: SortKey = .name
    @Published var sortAscending: Bool = true
    @Published var showHidden: Bool = false
    @Published var searchText: String = "" {
        didSet {
            if oldValue != searchText { resetSearchPages() }
            if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                searchScopeOverride = nil
                if searchKind != .all { searchKind = .all }
            }
        }
    }
    @Published var inspectorVisible: Bool = true
    @Published var scanState: ScanState?
    @Published var packageStatus: String?
    var packageTask: Task<Void, Never>?
    @Published var backupStatus: String?
    var backupTask: Task<Void, Never>?
    var backupSource: IndexStorage.LoadedIndex? {
        guard canChangeWorkspace, !choosingWorkspace, !indexNeedsRecovery else { return nil }
        return loadedIndex
    }
    @Published var pendingPackages = 0
    private var writingSnapshot = false
    @Published var errorMessage: String?
    @Published var removalRequest: Volume?
    @Published var showingDriveSwitcher = false
    @Published var poolFilter: PoolFilter = .all
    var lastPoolVolumeID: Volume.ID?
    @Published var poolOrder = PoolOrder(rawValue: UserDefaults.standard.string(forKey: "PoolOverviewOrder") ?? "") ?? .connected {
        didSet { UserDefaults.standard.set(poolOrder.rawValue, forKey: "PoolOverviewOrder") }
    }

    var poolInventory: PoolInventory {
        PoolInventory(volumes, online: isMounted, filter: poolFilter, order: poolOrder)
    }
    @Published var refreshToken: Int = 0 {
        didSet {
            resetSearchPages()
            cachedSearch = nil
            visibleDirectories.removeAll(keepingCapacity: true)
            pageCache.removeAll()
            cachedVisibleItemCount = 0
            for handle in livePages.values { handle.pages?.sortTask?.cancel() }
            livePages.removeAll()
        }
    }

    struct DirectoryRevision: Equatable {
        let indexRevision: Int
        let showHidden: Bool
        let measuredOrder: Int
    }

    var directoryRevision: DirectoryRevision {
        DirectoryRevision(indexRevision: refreshToken, showHidden: showHidden, measuredOrder: measuredOrder)
    }

    /// 页面：硬盘池 / 浏览（记住上次停在哪）
    @Published var screen: Screen = Screen(rawValue: UserDefaults.standard.string(forKey: "Screen") ?? "") ?? .pool {
        didSet {
            if oldValue != screen { resetSearchPages() }
            UserDefaults.standard.set(screen.rawValue, forKey: "Screen")
        }
    }

    /// 新扫描默认深度（1…8），默认 5
    @Published var defaultDepth: Int = {
        let saved = UserDefaults.standard.integer(forKey: "DefaultDepth")
        return saved >= 1 && saved <= 8 ? saved : LibraryStore.defaultScanDepth
    }() {
        didSet {
            defaultDepth = min(max(defaultDepth, 1), 8)
            UserDefaults.standard.set(defaultDepth, forKey: "DefaultDepth")
        }
    }

    /// 分栏视图里当前选中的链路（每栏一个选中项）
    @Published var columnChain: [Node] = []

    enum SearchScope {
        case current
        case all
    }

    /// nil = 跟随当前页面（硬盘池搜全部，进了某块盘只搜这块）
    @Published var searchScopeOverride: SearchScope? {
        didSet { if oldValue != searchScopeOverride { resetSearchPages() } }
    }
    @Published var searchKind: SearchKind = .all {
        didSet { if oldValue != searchKind { resetSearchPages() } }
    }

    private var forwardStack: [Node] = []
    private var loadedIndex: IndexStorage.LoadedIndex? {
        didSet { historyByVolume = Dictionary(grouping: loadedIndex?.scanHistory ?? [], by: \.volumeID) }
    }
    private var inspectorBeforePool = true

    private final class ScanToken: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false

        var isCancelled: Bool { lock.withLock { cancelled } }
        func cancel() { lock.withLock { cancelled = true } }
    }

    /// 只用于等待队列期间识别路径是否被替换，从不跨启动保存。
    private struct ScanTarget: Equatable {
        let deviceNumber: UInt64
        let fileNumber: UInt64

        init?(at url: URL) {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                  let device = attributes[.systemNumber] as? NSNumber,
                  let file = attributes[.systemFileNumber] as? NSNumber else { return nil }
            deviceNumber = device.uint64Value
            fileNumber = file.uint64Value
        }
    }

    private struct ScanJob {
        let id = UUID()
        let token = ScanToken()
        let url: URL
        let depth: Int
        let existingID: Volume.ID?
        let existingRoot: ObjectIdentifier?
        let target: ScanTarget?
        let sourceIdentity: IndexedSourceIdentity?
        let changesScope: Bool
        var isNew: Bool { existingID == nil }
    }
    private var scanQueue: [ScanJob] = []
    private var activeScan: ScanJob?

    func isScanning(_ volume: Volume) -> Bool {
        scanState?.volumeID == volume.id
    }

    struct ScanState: Equatable {
        var name: String
        var scanned: Int
        var volumeID: Volume.ID?
        var saving = false
    }

    // MARK: - 存储路径

    /// 改名后 bundle id 变了，把旧的偏好（视图、上次位置、扫描深度）带过来
    static func migrateLegacyDefaultsIfNeeded() {
        guard !IndexStorage.isTrial else { return }
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: "ViewMode") == nil,
              defaults.object(forKey: "BrandVariant") == nil else { return }
        guard let legacy = UserDefaults(suiteName: "com.cyan.driveshell") else { return }
        for key in ["ViewMode", "LastPaths", "DefaultDepth", "ShowHidden", "Screen"] {
            if let value = legacy.object(forKey: key) {
                defaults.set(value, forKey: key)
            }
        }
    }

    var indexFilePath: String { (workspaceURL?.appendingPathComponent("index.sqlite") ?? IndexStorage.indexURL).path }
    var indexNeedsRecovery: Bool { loadedIndex?.needsRecovery == true }
    var canRestoreIndexBackup: Bool { loadedIndex?.hasBackup == true }

    func confirmIndexRecovery() -> Bool {
        guard indexNeedsRecovery else { return true }
        let alert = NSAlert()
        alert.messageText = "恢复本机索引？"
        alert.informativeText = "应用会保存恢复后的索引。如有无法读取的原文件，会另存保留。"
        alert.addButton(withTitle: "恢复索引")
        alert.addButton(withTitle: "取消")
        return alert.runModal() == .alertFirstButtonReturn
    }

    func restoreIndexBackup() {
        guard canRestoreIndexBackup, confirmIndexRecovery() else { return }
        do {
            try writeIndex(volumes, allowRecovery: true)
            errorMessage = "已恢复上次索引备份。"
        } catch {
            errorMessage = "恢复失败：\(error.localizedDescription)"
        }
    }

    // MARK: - 生命周期

    /// 双击 .cyan 时 AppDelegate 拿不到 SwiftUI 的 @StateObject，借这两个入口递过来
    static weak var shared: LibraryStore?
    static var pendingImport: URL?
    static var pendingWorkspace: URL?
    @Published private(set) var openingIndex = false
    @Published private(set) var choosingWorkspace = false
    @Published private(set) var workspaceIssue: String?
    @Published private(set) var migratingWorkspace = false
    var workspaceURL: URL? { loadedIndex?.directory }
    var canChangeWorkspace: Bool {
        !openingIndex && !writingSnapshot && backupStatus == nil && activeScan == nil && scanState == nil &&
            packageStatus == nil && pendingPackages == 0 && depthRequest == nil
    }

    init(backgroundLoad: Bool = false, readOnly: Bool = false) {
        LibraryStore.migrateLegacyDefaultsIfNeeded()
        LibraryStore.shared = self
        if backgroundLoad {
            choosingWorkspace = true
            if let pending = Self.pendingWorkspace {
                Self.pendingWorkspace = nil
                openWorkspace(pending)
            } else if IndexStorage.hasSelection { openWorkspace() }
        } else {
            install(IndexStorage.load(readOnly:readOnly), restoreBrowsingLocation: !readOnly)
            openPendingImport()
        }
    }

    func showWorkspacePicker(_ visible: Bool) {
        guard canChangeWorkspace, visible || loadedIndex != nil else { return }
        workspaceIssue = nil
        choosingWorkspace = visible
        if !visible { openPendingImport() }
    }

    /// 首次创建、手动选择和上次位置重试都在后台读取。成功前不替换当前工作库。
    func openWorkspace(_ url: URL? = nil, create: Bool = false, migrate: Bool = false, legacySource: URL? = nil) {
        if openingIndex, let url, !create { Self.pendingWorkspace = url; return }
        guard canChangeWorkspace else {
            errorMessage = "请等当前扫描或导入导出结束，再切换工作库。"
            return
        }
        openingIndex = true
        migratingWorkspace = create && migrate
        workspaceIssue = nil
        Task {
            do {
                let index = try await Task.detached(priority: .userInitiated) {
                    if let url { return try IndexStorage.activate(url, create:create, migrate:migrate, legacySource:legacySource) }
                    return try IndexStorage.reopen()
                }.value
                if create { setWorkspaceIcon(at:index.directory) }
                install(index)
                choosingWorkspace = false
            } catch {
                let message = (error as? CocoaError)?.code == .fileWriteFileExists
                    ? "该位置已有同名工作库。请打开已有工作库，或换一个名称。"
                    : error.localizedDescription
                if choosingWorkspace { workspaceIssue = message } else { errorMessage = message }
            }
            migratingWorkspace = false
            openingIndex = false
            if let pending = Self.pendingWorkspace {
                Self.pendingWorkspace = nil
                openWorkspace(pending)
            } else if !choosingWorkspace { openPendingImport() }
        }
    }

    func setWorkspaceIcon(at directory: URL) {
        guard let resource = Bundle.main.url(forResource:"AppIcon", withExtension:"icns"),
              let icon = NSImage(contentsOf:resource) else { return }
        NSWorkspace.shared.setIcon(icon, forFile:directory.path, options:[])
    }

    private func openPendingImport() {
        if let url = LibraryStore.pendingImport {
            LibraryStore.pendingImport = nil
            DispatchQueue.main.async { [weak self] in
                self?.importLibraryPackage(from: url)
            }
        }
    }

    private func install(_ result: IndexStorage.LoadedIndex, restoreBrowsingLocation: Bool = true) {
        showingDriveSwitcher = false
        poolFilter = .all
        lastPoolVolumeID = nil
        removalRequest = nil
        if loadedIndex != nil {
            childMeasureTask?.cancel()
            volumes = []
            selectedVolumeID = nil
            path = []
            forwardStack = []
            columnChain = []
            clearSelection()
            searchText = ""
            searchFailure = nil
            exactFolders.removeAll()
            mountedIdentities.removeAll()
            refreshToken &+= 1
        }
        loadedIndex = result
        volumes = result.volumes
        errorMessage = result.warning
        if let first = volumes.first {
            selectedVolumeID = first.id
            // 只读命令行导出从根目录开始，不能替用户认领旧版浏览位置。
            if restoreBrowsingLocation {
                migrateLegacyLocationsIfNeeded()
                restoreLocation(for: first)
            }
        }
        // 在硬盘池里收起简介栏；回到浏览页时再展开
        inspectorVisible = (screen == .browser)
        inspectorBeforePool = true
    }

    // MARK: - 记住上次浏览位置

    private struct LastLocation: Codable {
        let rootPath: String
        let scope: ScanScope
        let source: IndexedSourceIdentity?
        let names: [String]
        let rows: [Int64]

        init(_ volume: Volume, names: [String], rows: [Int64] = []) {
            rootPath = volume.path
            scope = volume.scope
            source = volume.sourceIdentity
            self.names = names
            self.rows = rows
        }

        func matches(_ volume: Volume) -> Bool {
            guard rootPath == volume.path, scope == volume.scope else { return false }
            if source == volume.sourceIdentity { return true }
            guard let source, let current = volume.sourceIdentity else { return false }
            return source.matches(current, for: scope)
        }

        static func key(_ library: UUID, _ volume: Volume) -> String {
            "LastPaths.v2.\(library.uuidString).\(volume.id.uuidString)"
        }

        func save(to key: String) {
            if let data = try? PropertyListEncoder().encode(self) {
                UserDefaults.standard.set(data, forKey:key)
            }
        }
    }

    // 1.43 只记卷 UUID，备份与原库可能共用它。每条旧记录只认领一次，保留原键供旧版使用。
    private func migrateLegacyLocationsIfNeeded() {
        guard let library = loadedIndex?.libraryID else { return }
        let defaults = UserDefaults.standard
        let marker = "LastPaths.v2.\(library.uuidString).migrated"
        guard !defaults.bool(forKey:marker), let legacy = defaults.dictionary(forKey:"LastPaths") else { return }
        for volume in volumes {
            let id = volume.id.uuidString
            let owner = "LastPaths.v2.owner.\(id)"
            guard let names = legacy[id] as? [String], !names.isEmpty,
                  names.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("/") }),
                  defaults.object(forKey:owner) == nil else { continue }
            let key = LastLocation.key(library, volume)
            if defaults.object(forKey:key) == nil {
                LastLocation(volume, names:names).save(to:key)
            }
            defaults.set(library.uuidString, forKey:owner)
        }
        defaults.set(true, forKey:marker)
    }

    private func persistLocation() {
        guard let library = loadedIndex?.libraryID, let volume = selectedVolume else { return }
        LastLocation(volume, names:path.map(\.name), rows:path.map(\.rowID))
            .save(to:LastLocation.key(library, volume))
    }

    private func lastLocation(for volume: Volume) -> LastLocation? {
        guard let library = loadedIndex?.libraryID,
              let data = UserDefaults.standard.data(forKey:LastLocation.key(library, volume)),
              let location = try? PropertyListDecoder().decode(LastLocation.self, from:data),
              location.matches(volume) else { return nil }
        return location
    }

    /// 快速切盘只读已保存的目录名，不查快照，也不探测原盘。
    func lastLocationNames(for volume: Volume) -> [String] {
        lastLocation(for:volume)?.names ?? []
    }

    func restoreLocation(for volume: Volume) {
        guard let location = lastLocation(for:volume), !location.names.isEmpty else {
            path = []
            return
        }
        path = resolve(names:location.names, in:volume.root, rows:location.rows)
        // 旧记录和重扫后的路径只需按名找一次。缺少某一级时保留原记录。
        if path.count == location.names.count, path.map(\.rowID) != location.rows,
           volume.root === selectedVolume?.root { persistLocation() }
    }

    /// 按名字逐级找回路径（重新索引后旧节点对象已经失效）
    func resolve(names: [String], in root: Node, rows: [Int64] = []) -> [Node] {
        var node = root
        var chain: [Node] = []
        for (level, name) in names.enumerated() {
            let match: Node?
            if let snapshot = node.snapshot {
                // 行号只是提示。重扫后同一行可能已属于另一目录，缓存命中时也要校验父节点。
                if level < rows.count, rows[level] > node.rowID,
                   let candidate = try? snapshot.node(rows[level], parent:node),
                   candidate.parent === node, candidate.isFolder, candidate.name == name {
                    match = candidate
                } else {
                    match = snapshot.child(named:name, of:node)
                }
            } else { match = node.children?.first(where: { $0.name == name && $0.isFolder }) }
            guard let next = match else { break }
            chain.append(next)
            node = next
        }
        return chain
    }

    private func writeIndex(_ volumes: [Volume], allowRecovery: Bool = false) throws {
        guard !writingSnapshot, backupStatus == nil else { throw IndexStorage.StorageError.busy }
        guard let loadedIndex else { throw IndexStorage.StorageError.inaccessible }
        self.loadedIndex = try IndexStorage.write(volumes, from: loadedIndex, allowRecovery: allowRecovery)
    }

    func history(for volume: Volume) -> [ScanHistoryEntry] {
        historyByVolume[volume.id] ?? []
    }

    // MARK: - 当前状态

    var selectedVolume: Volume? {
        guard let id = selectedVolumeID else { return volumes.first }
        return volumes.first { $0.id == id }
    }

    var currentFolder: Node? {
        path.last ?? selectedVolume?.root
    }

    var currentTitle: String {
        if screen == .pool { return "硬盘池" }
        return path.last?.name ?? selectedVolume?.displayName ?? "Cyan Clone"
    }

    var poolSubtitle: String {
        guard !volumes.isEmpty else { return "还没有硬盘 · 点「＋」开始" }
        let devices = volumes.filter { $0.isDevice }.count
        let folders = volumes.count - devices
        if devices == 0 { return "\(folders) 个文件夹" }
        return folders == 0 ? "\(devices) 份整盘索引" : "\(devices) 份整盘索引 · \(folders) 个文件夹"
    }

    var currentSubtitle: String {
        if screen == .pool { return poolSubtitle }
        guard let folder = currentFolder else { return "未选择硬盘" }
        let count = browserChildren(of: folder).count
        return "\(count) 个项目 · 索引深度 \(selectedVolume?.maxDepth ?? 3) 级"
    }

    var canGoBack: Bool { canReturnToSearch || !path.isEmpty }
    var canGoForward: Bool { !forwardStack.isEmpty }

    var selectedNode: Node? {
        selectedNodes.last
    }

    private struct VisibleDirectory {
        weak var folder: Node?
        let showHidden: Bool
        var nodes: [Node]
    }

    private var visibleDirectories: [ObjectIdentifier: VisibleDirectory] = [:]
    private var cachedVisibleItemCount = 0
    private var pageCache: [ObjectIdentifier:DirectoryPages] = [:]
    // 展开的列表仍持有各分段。常驻缓存换批时保留其弱引用，避免反复启动相同排序。
    private struct PageHandle { weak var pages: DirectoryPages? }
    private var livePages: [ObjectIdentifier:PageHandle] = [:]
    var isSortingDirectory: Bool { livePages.values.contains { $0.pages?.sortTask != nil } }

    func browserChildren(of folder: Node) -> BrowserNodes {
        guard let snapshot = folder.snapshot, sortKey != .kind, folder.childCount > 512 else {
            return BrowserNodes(visibleChildren(of:folder))
        }
        let key = ObjectIdentifier(folder)
        if let cached = livePages[key]?.pages {
            if cached.key == sortKey, cached.showHidden == showHidden, cached.ascending == sortAscending {
                return BrowserNodes(cached)
            }
            cached.sortTask?.cancel()
        }
        do {
            let pages = try DirectoryPages(folder:folder, db:snapshot, showHidden:showHidden, ascending:sortAscending, key:sortKey)
            if pageCache.count >= 16 ||
                (sortKey != .name && pageCache.values.reduce(folder.childCount, { $0 + $1.folder.childCount }) > 2_000_000) {
                pageCache.removeAll(keepingCapacity:true)
                livePages = livePages.filter { $0.value.pages != nil }
            }
            pageCache[key] = pages
            livePages[key] = PageHandle(pages:pages)
            if sortKey != .name, pages.count > 1 { sortPages(pages, snapshot:snapshot) }
            return BrowserNodes(pages)
        } catch {
            snapshot.report(error)
            return []
        }
    }

    /// 首次排序仍可按名称浏览，排序完成只刷新目录行，不影响搜索、路径或选区。
    private func sortPages(_ pages: DirectoryPages, snapshot: DiskSnapshot) {
        let folderID = pages.folder.rowID, identity = ObjectIdentifier(pages.folder)
        let children = pages.folder.childCount, visible = pages.count
        let key = pages.key, hidden = pages.showHidden
        pages.sortTask = Task(priority:.userInitiated) { [weak self, weak pages] in
            defer { pages?.sortTask = nil }
            guard !Task.isCancelled else { return }
            self?.objectWillChange.send()
            do {
                let sorted = try await DirectoryOrder.read(snapshot:snapshot, folderID:folderID, key:key,
                                                           showHidden:hidden, children:children, visible:visible)
                guard !Task.isCancelled, let self, let pages, livePages[identity]?.pages === pages else { return }
                var measured: [(id:Int64, bytes:Int64)] = []
                if key == .size {
                    for value in exactFolders.values where value.snapshot === snapshot && value.parentID == folderID {
                        measured.append((value.rowID, value.displayed))
                    }
                }
                pages.install(sorted, measured:measured)
                measuredOrder &+= 1
            } catch {
                guard !Task.isCancelled else { return }
                snapshot.report(error)
                self?.objectWillChange.send()
            }
        }
    }

    func visibleChildren(of folder: Node) -> [Node] {
        let key = ObjectIdentifier(folder)
        if let cached = visibleDirectories[key] {
            if cached.folder === folder, cached.showHidden == showHidden { return cached.nodes }
            cachedVisibleItemCount -= cached.nodes.count
        }

        let children = orderedChildren(of: folder)
        let visible = !showHidden && children.contains(where: \.isHiddenName)
            ? children.filter { !$0.isHiddenName } : children
        // 把缓存限制在近期用到的目录，避免在浏览后长期留住大批条目。
        if visibleDirectories.count >= 32 || cachedVisibleItemCount + visible.count > 250_000 {
            visibleDirectories.removeAll(keepingCapacity: true)
            cachedVisibleItemCount = 0
        }
        visibleDirectories[key] = VisibleDirectory(folder: folder, showHidden: showHidden, nodes: visible)
        cachedVisibleItemCount += visible.count
        return visible
    }

    private func orderedChildren(of folder: Node) -> [Node] {
        guard sortKey == .size, folder.partial, !exactFolders.isEmpty else {
            return folder.orderedChildren(key: sortKey, ascending: sortAscending)
        }
        // 按列表实际显示的大小排序，不将临时测量值写回目录树。
        return (folder.children ?? []).sorted(by: sizeIsOrdered)
    }

    private func sizeIsOrdered(_ a: Node, _ b: Node) -> Bool {
        let (a, b) = sortAscending ? (a, b) : (b, a)
        let lhs = displayedBytes(for: a), rhs = displayedBytes(for: b)
        return lhs == rhs ? Node.nameIsOrdered(a, b) : lhs < rhs
    }

    private struct MountedIdentity {
        let checkedAt: ContinuousClock.Instant
        let source: IndexedSourceIdentity?
    }

    private var mountedIdentities: [String: MountedIdentity] = [:]
    @Published private(set) var connectionRevision = 0

    func refreshConnections() {
        mountedIdentities.removeAll(keepingCapacity: true)
        connectionRevision &+= 1
    }

    func isMounted(_ volume: Volume) -> Bool {
        guard let expected = volume.sourceIdentity else { return FileManager.default.fileExists(atPath: volume.path) }
        let now = ContinuousClock.now
        let source: IndexedSourceIdentity?
        if let cached = mountedIdentities[volume.path], cached.checkedAt.duration(to: now) < .milliseconds(500) {
            source = cached.source
        } else {
            source = IndexedSourceIdentity.probe(at: URL(fileURLWithPath: volume.path))
            if mountedIdentities.count >= 128 { mountedIdentities.removeAll(keepingCapacity: true) }
            mountedIdentities[volume.path] = MountedIdentity(checkedAt: now, source: source)
        }
        let scope: ScanScope = volume.scope == .folder && !expected.canIdentifyFolder ? .device : volume.scope
        return source.map { expected.matches($0, for: scope) } == true
    }

    private nonisolated static func matchesMountedSource(at url: URL, expected: IndexedSourceIdentity?, scope: ScanScope) -> Bool {
        guard let expected else { return FileManager.default.fileExists(atPath: url.path) }
        let effectiveScope: ScanScope = scope == .folder && !expected.canIdentifyFolder ? .device : scope
        return IndexedSourceIdentity.probe(at: url).map { expected.matches($0, for: effectiveScope) } == true
    }

    struct MountedVolume: Identifiable {
        var id: String { url.path }
        let name: String
        let url: URL
    }

    var mountedUnindexed: [MountedVolume] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: "/Volumes") else { return [] }
        let indexed = Set(volumes.filter { isMounted($0) }.map { URL(fileURLWithPath: $0.path).standardizedFileURL.path })
        return names
            .filter { !$0.hasPrefix(".") }
            .map { "/Volumes/\($0)" }
            .filter { path in
                var isDir: ObjCBool = false
                fm.fileExists(atPath: path, isDirectory: &isDir)
                return isDir.boolValue && !indexed.contains(URL(fileURLWithPath: path).standardizedFileURL.path)
            }
            .map { MountedVolume(name: ($0 as NSString).lastPathComponent, url: URL(fileURLWithPath: $0)) }
    }

    // MARK: - 导航

    func showPool() {
        discardSearchReturn()
        if screen != .pool { inspectorBeforePool = inspectorVisible }
        searchScopeOverride = nil
        searchText = ""
        screen = .pool
        inspectorVisible = false
    }

    /// 回到浏览页时恢复简介栏状态
    private func enterBrowser() {
        if screen != .browser { inspectorVisible = inspectorBeforePool }
        screen = .browser
    }

    /// 从硬盘池点进某块盘，可指定落到哪个文件夹
    func openVolume(_ volume: Volume, at node: Node? = nil) {
        discardSearchReturn()
        if screen == .pool { lastPoolVolumeID = volume.id }
        searchScopeOverride = nil
        selectedVolumeID = volume.id
        forwardStack = []
        if let node {
            var chain = node.chainToRoot()
            if !node.isFolder { chain = Array(chain.dropLast()) }
            path = chain
        } else {
            path = []
        }
        columnChain = []
        selectOnly(node)
        enterBrowser()
        persistLocation()
    }

    func selectVolume(_ id: Volume.ID?) {
        guard id != selectedVolumeID else {
            enterBrowser()
            return
        }
        enterBrowser()
        searchScopeOverride = nil
        selectedVolumeID = id
        forwardStack = []
        clearSelection()
        columnChain = []
        if let volume = volumes.first(where: { $0.id == id }) {
            restoreLocation(for: volume)
        } else {
            path = []
        }
    }

    func enter(_ node: Node) {
        guard node.isFolder else { return }
        forwardStack.removeAll()
        path.append(node)
        columnChain = []
        clearSelection()
        persistLocation()
    }

    func goBack() {
        guard let previous = searchReturn, canReturnToSearch else {
            goUp()
            return
        }
        discardSearchReturn()
        if previous.screen == .pool { showPool() }
        selectedVolumeID = previous.volumeID
        path = previous.path
        columnChain = previous.columns
        forwardStack = previous.forward
        updateSelection(previous.selection, ids: previous.selectedIDs)
        rangeAnchor = previous.anchor
        persistLocation()

        // 查询条件变化会重置页码，最后再恢复原页游标和待定位的结果。
        searchText = previous.text
        searchScopeOverride = previous.scope
        searchKind = previous.request.kind
        pageStarts = previous.pages
        restoredSearchResult = previous.result
    }

    func goForward() {
        guard let next = forwardStack.popLast() else { return }
        path.append(next)
        selectOnly(next)
        columnChain = []
        persistLocation()
    }

    /// 直接跳到某条目录链路（面包屑用）
    func go(to chain: [Node]) {
        forwardStack = []
        path = chain.filter { $0.isFolder }
        columnChain = []
        clearSelection()
        persistLocation()
    }

    func goUp() {
        if let last = path.popLast() {
            forwardStack.append(last)
            selectOnly(last)
            columnChain = []
            persistLocation()
        }
    }

    func revealInFinder(_ node: Node) {
        guard let volume = selectedVolume, let url = urlFor(node) else { return }
        revealInFinder(node, url:url, volume:volume)
    }

    func revealInFinder(_ hit: SearchHit) {
        guard let volume = volumes.first(where: { $0.id == hit.volumeID && $0.root === hit.ancestors.first }) else { return }
        revealInFinder(hit.node, url:URL(fileURLWithPath:hit.fullPath), volume:volume)
    }

    private func revealInFinder(_ node: Node, url: URL, volume: Volume) {
        guard chainNames(for:node).allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("/") && !$0.contains("\0") })
        else { errorMessage = "这条索引的文件路径无效。"; return }
        guard Self.matchesMountedSource(at: URL(fileURLWithPath: volume.path), expected: volume.sourceIdentity, scope: volume.scope),
              FileManager.default.fileExists(atPath: url.path) else {
            errorMessage = "无法在原来源中找到「\(node.name)」。请检查是否插入了正确的硬盘。"
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func revealVolumeInFinder(_ volume: Volume) {
        let url = URL(fileURLWithPath: volume.path)
        guard Self.matchesMountedSource(at: url, expected: volume.sourceIdentity, scope: volume.scope) else {
            errorMessage = "无法确认「\(volume.name)」的原来源，请检查硬盘后再打开。"
            return
        }
        NSWorkspace.shared.open(url)
    }

    /// 用当前路径拼出真实文件路径
    func urlFor(_ node: Node) -> URL? {
        guard let volume = selectedVolume else { return nil }
        let names = chainNames(for: node)
        var url = URL(fileURLWithPath: volume.path)
        for n in names { url.appendPathComponent(n) }
        return url
    }

    func chainNames(for node: Node) -> [String] {
        var names: [String] = []
        var cur: Node? = node
        while let c = cur, c.parent != nil {
            names.insert(c.name, at: 0)
            cur = c.parent
        }
        return names
    }

    func pathText(for node: Node) -> String {
        guard let volume = selectedVolume else { return node.name }
        let names = chainNames(for: node)
        if names.isEmpty { return volume.path }
        return ([volume.path] + names).joined(separator: "/")
    }

    func copyPath(_ node: Node) {
        copyPathText(pathText(for:node))
    }

    func copyPathText(_ path: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(path, forType: .string)
    }

    func copyName(_ node: Node) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(node.name, forType: .string)
    }

    // MARK: - 按需实测文件夹真实大小

    /// 实测仅用于本次浏览。重新导入保留 UUID 的快照时，旧测量值也不能沿用。
    struct FolderMeasure {
        weak var node: Node?
        weak var snapshot: DiskSnapshot?
        let rowID: Int64
        let parentID: Int64?
        let displayed: Int64
        var bytes: Int64
        var items: Int
        var complete: Bool        // false = 有子项读不了，bytes 仍只是下限
    }

    /// 索引里文件夹的 total 只累加了"已展开"的部分，深度截断后仅是下限。
    /// 真正查看这个文件夹时，后台递归实测一次精确值。
    @Published private var exactFolders: [UUID: FolderMeasure] = [:]
    @Published private var measuredOrder = 0

    func measurement(for node: Node) -> FolderMeasure? {
        guard let value = exactFolders[node.id] else { return nil }
        // 换页后同一快照的节点可能被重新解码。仅在快照和行号都相同时沿用实测值。
        if let snapshot = node.snapshot {
            return value.snapshot === snapshot && value.rowID == node.rowID ? value : nil
        }
        return value.node === node ? value : nil
    }

    private func displayedBytes(for node: Node) -> Int64 {
        guard node.partial, let m = measurement(for: node) else { return node.total }
        return m.complete ? m.bytes : max(m.bytes, node.total)
    }

    func ensureExactSize(for node: Node) async {
        guard node.isFolder, node.partial, measurement(for: node)?.complete != true else { return }
        guard let volume = selectedVolume, let url = urlFor(node) else { return }
        let origin = URL(fileURLWithPath: volume.path)
        guard let m = await Self.measureFolder(url, origin: origin, source: volume.sourceIdentity,
                                               scope: volume.scope, timeLimit: nil),
              !Task.isCancelled, selectedVolume?.root === volume.root else { return }
        store(m, for: node)
    }

    /// 在后台执行，并继承发起任务的取消信号。预估超时后仍可通过选中项目精测。
    private nonisolated static func measureFolder(_ url: URL, origin: URL, source: IndexedSourceIdentity?,
                                                   scope: ScanScope, timeLimit: TimeInterval?) async
        -> (bytes: Int64, items: Int, complete: Bool)? {
        guard !Task.isCancelled,
              matchesMountedSource(at: origin, expected: source, scope: scope),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        let result = Scanner.measure(at: url, timeLimit: timeLimit, isCancelled: { Task.isCancelled })
        guard !Task.isCancelled, matchesMountedSource(at: origin, expected: source, scope: scope) else { return nil }
        return result
    }

    /// 父目录的精测已经包含子目录。把子目录的差额向上累加会重复统计，并污染离线快照。
    private func store(_ m: (bytes: Int64, items: Int, complete: Bool), for node: Node) {
        if let old = measurement(for: node),
           old.complete || (!m.complete && old.bytes >= m.bytes) { return }
        cachedSelectionDetails = nil
        let previousBytes = displayedBytes(for: node)
        exactFolders[node.id] = FolderMeasure(node:node, snapshot:node.snapshot, rowID:node.rowID,
            parentID:node.parent?.rowID, displayed:m.complete ? m.bytes : max(m.bytes, node.total),
            bytes:m.bytes, items:m.items, complete:m.complete)
        if sortKey == .size, previousBytes != displayedBytes(for: node), let parent = node.parent {
            updateSizeOrder(of: node, in: parent)
        }
    }

    /// 实测可能连续返回 24 次。已排序目录只需挪动变更项，无需每次全量重排。
    private func updateSizeOrder(of node: Node, in parent: Node) {
        let key = ObjectIdentifier(parent)
        if let pages = livePages[key]?.pages {
            pages.updateSizes([(node.rowID, displayedBytes(for:node))])
            if let cached = visibleDirectories.removeValue(forKey:key) { cachedVisibleItemCount -= cached.nodes.count }
            measuredOrder &+= 1
            return
        }
        guard var cached = visibleDirectories.removeValue(forKey: key) else {
            measuredOrder &+= 1
            return
        }
        defer { visibleDirectories[key] = cached }
        guard let index = cached.nodes.firstIndex(where: { $0 === node }) else { return }
        let previousOK = index == 0 || !sizeIsOrdered(node, cached.nodes[index - 1])
        let nextOK = index + 1 == cached.nodes.count || !sizeIsOrdered(cached.nodes[index + 1], node)
        if previousOK && nextOK { return }
        cached.nodes.remove(at: index)
        var low = 0, high = cached.nodes.count
        while low < high {
            let mid = (low + high) / 2
            if sizeIsOrdered(cached.nodes[mid], node) { low = mid + 1 }
            else { high = mid }
        }
        cached.nodes.insert(node, at: low)
        measuredOrder &+= 1
    }

    /// 列表 / 简介里统一的大小文案：已实测过就用实测值，否则用索引里记录的（可能是下限）
    func sizeString(for node: Node) -> String {
        if node.isFolder, let m = measurement(for: node) {
            if m.complete { return Fmt.bytes(m.bytes) }
            return "≥ \(Fmt.bytes(max(m.bytes, node.total)))"
        }
        if node.partial, node.total > 0 { return "≥ \(Fmt.bytes(node.total))" }
        return Fmt.size(node)
    }

    /// 进入一个文件夹后，把它下面"没展开"的子文件夹排队实测一遍，
    /// 这样列表里看到的也是真实大小。数量与耗时都设上限，切换目录时取消。
    private var childMeasureTask: Task<Void, Never>?

    func measureChildren(of folder: Node?, limit: Int = 24, timeLimit: TimeInterval = 0.8) {
        childMeasureTask?.cancel()
        childMeasureTask = nil
        guard let folder, folder.partial, let volume = selectedVolume else { return }

        let candidates = folder.snapshot?.children(of: folder,
            clause:"AND kind='folder' AND (flags & 1) != 0 ORDER BY id LIMIT ?", arguments:[Int64(limit)])
            ?? folder.children ?? []
        let targets: [(Node, URL)] = candidates.lazy
            .filter { $0.isFolder && $0.partial && self.measurement(for: $0) == nil }
            .prefix(limit)
            .compactMap { n in self.urlFor(n).map { (n, $0) } }
        guard !targets.isEmpty else { return }

        let origin = URL(fileURLWithPath: volume.path)
        let source = volume.sourceIdentity
        let scope = volume.scope
        childMeasureTask = Task(priority: .utility) { [weak self] in
            for (node, url) in targets {
                guard !Task.isCancelled, self?.selectedVolume?.root === volume.root else { return }
                if self?.measurement(for: node)?.complete == true { continue }
                guard let m = await Self.measureFolder(url, origin: origin, source: source, scope: scope,
                                                       timeLimit: timeLimit),
                      !Task.isCancelled, self?.selectedVolume?.root === volume.root else { return }
                self?.store(m, for: node)
            }
        }
    }

    struct SelectionDetails {
        let bytes: Int64
        let pending: Bool
        let folderCount: Int
        let commonParent: Node?
    }

    private var cachedSelectionDetails: SelectionDetails?

    /// 状态栏和简介共用一次选区统计，滚动时直接读取缓存。
    var selectionDetails: SelectionDetails {
        if let cachedSelectionDetails { return cachedSelectionDetails }

        var total: Int64 = 0
        var pending = false
        var folderCount = 0
        var commonParent = selectedNodes.first?.parent
        for n in selectedNodes {
            if commonParent?.id != n.parent?.id { commonParent = nil }
            if n.kind == .symlink { continue }
            if n.isFolder {
                folderCount += 1
                if n.partial {
                    if let m = measurement(for: n) {
                        total += displayedBytes(for: n)
                        if !m.complete { pending = true }
                    } else {
                        total += max(0, n.total)
                        pending = true
                    }
                } else {
                    total += max(0, n.total)
                }
            } else if n.total >= 0 {
                total += n.total
            }
        }
        let details = SelectionDetails(bytes: total, pending: pending, folderCount: folderCount,
                                       commonParent: commonParent)
        cachedSelectionDetails = details
        return details
    }

    /// 多选时把还没实测的文件夹排进后台实测（限 24 个）
    func measureSelection() async {
        for n in selectedNodes.prefix(24) where n.isFolder && n.partial {
            guard !Task.isCancelled else { return }
            await ensureExactSize(for: n)
        }
    }

    func copyPaths(_ nodes: [Node]) {
        let text = nodes.map { pathText(for: $0) }.joined(separator: "\n")
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    // MARK: - 排序 / 显示

    func setSort(_ key: SortKey) {
        if sortKey == key {
            sortAscending.toggle()
        } else {
            sortKey = key
            sortAscending = true
        }
        refreshToken += 1
    }

    // MARK: - 搜索

    static let searchResultLimit = 800

    /// 每页仅保存续查位置，不让搜索结果随翻页一直驻留内存。
    struct SearchCursor: Hashable {
        let volumeIndex: Int
        let after: Int64
        static let first = SearchCursor(volumeIndex:0, after:1)
    }

    struct SearchRequest: Hashable {
        let query: String
        let volumeID: Volume.ID?
        let revision: Int
        let kind: SearchKind
        let cursor: SearchCursor
        let page: Int
    }

    /// 只留一次返回位置。结果仍只保存在 cachedSearch 中，跨盘返回时连同原浏览位置一起恢复。
    private struct SearchReturn {
        let request: SearchRequest
        let text: String
        let scope: SearchScope?
        let pages: [SearchCursor]
        let result: SearchHit.ResultID
        let screen: Screen
        let volumeID: Volume.ID?
        let path, columns, forward, selection: [Node]
        let selectedIDs: Set<Node.ID>
        let anchor: Node?
    }

    @Published private var searchReturn: SearchReturn?
    private var restoredSearchResult: SearchHit.ResultID?
    var canReturnToSearch: Bool {
        guard let searchReturn else { return false }
        return cachedSearch?.request == searchReturn.request
    }

    func discardSearchReturn() {
        if searchReturn != nil { searchReturn = nil }
        restoredSearchResult = nil
    }

    func takeRestoredSearchResult(for request: SearchRequest) -> SearchHit.ResultID? {
        guard request == currentSearchRequest else { return nil }
        defer { restoredSearchResult = nil }
        return restoredSearchResult
    }

    private var cachedSearch: (request: SearchRequest, hits: [SearchHit], next: SearchCursor?)?
    func cachedHits(for request: SearchRequest) -> [SearchHit]? {
        cachedSearch?.request == request ? cachedSearch?.hits : nil
    }
    @Published private var pageStarts: [SearchCursor] = []
    var searchPageNumber: Int { pageStarts.count + 1 }
    var hasNextSearchPage: Bool {
        cachedSearch?.request == currentSearchRequest && cachedSearch?.next != nil
    }
    func nextSearchPage() {
        guard hasNextSearchPage, let next = cachedSearch?.next else { return }
        restoredSearchResult = nil
        pageStarts.append(next)
    }
    func previousSearchPage() {
        guard !pageStarts.isEmpty else { return }
        restoredSearchResult = nil
        pageStarts.removeLast()
    }
    private func resetSearchPages() {
        discardSearchReturn()
        if !pageStarts.isEmpty { pageStarts.removeAll() }
    }
    @Published private(set) var searchFailure: String?

    var currentSearchRequest: SearchRequest { searchRequest(for: searchText) }

    private func searchRequest(for query: String) -> SearchRequest {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let current = term == searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return SearchRequest(
            query: term,
            volumeID: searchScope == .current ? selectedVolume?.id : nil,
            revision: refreshToken, kind: searchKind,
            cursor: current ? (pageStarts.last ?? .first) : .first, page:current ? searchPageNumber : 1
        )
    }

    var searchScope: SearchScope {
        if let override = searchScopeOverride { return override }
        return screen == .pool ? .all : .current
    }

    var searchScopeTitle: String {
        switch searchScope {
        case .all:
            return "全部硬盘"
        case .current:
            return selectedVolume?.displayName ?? "当前硬盘"
        }
    }

    struct SearchHit: Identifiable {
        let node: Node
        let ancestors: [Node]          // 从硬盘根开始
        let volumeName: String         // 显示名（可能是自定义的）
        let volumeID: Volume.ID
        let volumePath: String
        init(node: Node, ancestors: [Node], volume: Volume) {
            self.node = node
            self.ancestors = ancestors
            volumeName = volume.displayName
            volumeID = volume.id
            volumePath = volume.path
        }
        var id: Node.ID { node.id }
        struct ResultID: Hashable { let volume: Volume.ID; let item: Node.ID }
        var resultID: ResultID { ResultID(volume:volumeID, item:id) }
        var fullPath: String {
            let relative = (ancestors.dropFirst().map(\.name) + [node.name]).joined(separator:"/")
            return volumePath + (volumePath.hasSuffix("/") ? "" : "/") + relative
        }
        var parentPath: String {
            ancestors.dropFirst().map { $0.name }.joined(separator: " › ")
        }
        /// 硬盘名 › 一级 › 二级
        var displayPath: String {
            let path = parentPath
            return path.isEmpty ? volumeName : "\(volumeName) › \(path)"
        }
    }

    func search(_ query: String) -> [SearchHit] {
        let request = searchRequest(for: query)
        if searchFailure != nil { searchFailure = nil }
        guard !request.query.isEmpty else { return [] }
        if let cachedSearch, cachedSearch.request == request { return cachedSearch.hits }

        var hits: [SearchHit] = []
        var next: SearchCursor?
        do {
            for (index,volume) in searchTargets(for: request).enumerated().dropFirst(request.cursor.volumeIndex) {
                let available = Self.searchResultLimit - hits.count
                let after = index == request.cursor.volumeIndex ? request.cursor.after : 1
                if let snapshot = volume.root.snapshot {
                    let rows = try IndexSearch.matches(in:snapshot, query:request.query, limit:available + 1,
                                                       after:after, kind:request.kind)
                    try appendMatches(rows.prefix(available), volume:volume, snapshot:snapshot, to:&hits)
                    if rows.count > available { next = SearchCursor(volumeIndex:index, after:rows[available].id - 1) }
                } else {
                    var traversal = SearchTraversal(request:request, volume:volume, limit:available + 1, after:after)
                    while !traversal.advance(by: 4096) {}
                    hits += traversal.hits.prefix(available)
                    if traversal.hits.count > available { next = SearchCursor(volumeIndex:index, after:after + Int64(available)) }
                }
                if next != nil { break }
            }
            cachedSearch = (request, hits, next)
            return hits
        } catch {
            reportSearchFailure(error)
            return []
        }
    }

    func searchInteractively(_ request: SearchRequest, debounce: Bool = true) async -> [SearchHit]? {
        guard !Task.isCancelled, request == currentSearchRequest else { return nil }
        if searchFailure != nil { searchFailure = nil }
        guard !request.query.isEmpty else { return [] }
        if let cachedSearch, cachedSearch.request == request { return cachedSearch.hits }

        do {
            if debounce { try await Task.sleep(for: .milliseconds(150)) }
            var hits: [SearchHit] = []
            var next: SearchCursor?
            for (index,volume) in searchTargets(for: request).enumerated().dropFirst(request.cursor.volumeIndex) {
                guard !Task.isCancelled, request == currentSearchRequest else { return nil }
                let available = Self.searchResultLimit - hits.count
                let after = index == request.cursor.volumeIndex ? request.cursor.after : 1
                if let snapshot = volume.root.snapshot {
                    let worker = Task.detached(priority: .userInitiated) {
                        try IndexSearch.matches(in:snapshot, query:request.query, limit:available + 1,
                                                after:after, kind:request.kind)
                    }
                    let rows = try await withTaskCancellationHandler {
                        try await worker.value
                    } onCancel: { worker.cancel() }
                    // 按小批次恢复命中的节点，避免一次构造 800 条完整路径占满主线程。
                    let count = min(rows.count, available)
                    for start in stride(from: 0, to: count, by: 32) {
                        guard !Task.isCancelled, request == currentSearchRequest else { return nil }
                        let end = min(start + 32, count)
                        try appendMatches(rows[start..<end], volume: volume, snapshot: snapshot, to: &hits)
                        if end < count { await Task.yield() }
                    }
                    // 多读一个命中，下一页从该项的前一行开始，跨盘边界也无需从头搜索。
                    if rows.count > available { next = SearchCursor(volumeIndex:index, after:rows[available].id - 1) }
                } else {
                    // 尚未写入工作库的目录树仍按原有顺序分片搜索。
                    var traversal = SearchTraversal(request:request, volume:volume, limit:available + 1, after:after)
                    let clock = ContinuousClock()
                    while !traversal.advance(by: 128) {
                        guard request == currentSearchRequest else { return nil }
                        let deadline = clock.now.advanced(by: .milliseconds(5))
                        while clock.now < deadline, !traversal.advance(by: 128) {}
                        try await Task.sleep(for: .milliseconds(1))
                    }
                    hits += traversal.hits.prefix(available)
                    if traversal.hits.count > available { next = SearchCursor(volumeIndex:index, after:after + Int64(available)) }
                }
                if next != nil { break }
            }
            guard !Task.isCancelled, request == currentSearchRequest else { return nil }
            cachedSearch = (request, hits, next)
            return hits
        } catch {
            if !Task.isCancelled, request == currentSearchRequest { reportSearchFailure(error) }
            return nil
        }
    }

    private func searchTargets(for request: SearchRequest) -> [Volume] {
        guard let id = request.volumeID else { return volumes }
        return volumes.filter { $0.id == id }
    }

    private func reportSearchFailure(_ error: Error) {
        let message = "读取搜索索引失败：\(error.localizedDescription)"
        searchFailure = message
        errorMessage = message
    }

    private func appendMatches(_ rows: ArraySlice<IndexSearch.Match>, volume: Volume,
                               snapshot: DiskSnapshot, to hits: inout [SearchHit]) throws {
        var paths: [Int64: [Node]] = [:]
        for row in rows {
            let path = try paths[row.parentID] ?? snapshot.ancestors(of: row.id, root: volume.root)
            paths[row.parentID] = path
            let node = try snapshot.node(row.id, parent: path.last)
            hits.append(SearchHit(node:node, ancestors:path, volume:volume))
        }
    }

    /// 按索引现有顺序深度优先遍历，只保留当前目录栈和找到的项目。
    @MainActor
    private struct SearchTraversal {
        struct Folder {
            let node: Node
            var remainingChildren: ArraySlice<Node>
        }

        let request: SearchRequest
        let volume: Volume
        var skip: Int64
        let limit: Int
        var folders: [Folder] = []
        var hits: [SearchHit] = []

        init(request: SearchRequest, volume: Volume, limit: Int, after: Int64) {
            self.request = request
            self.volume = volume
            self.skip = after - 1
            self.limit = limit
            descend(into: volume.root)
        }

        mutating func advance(by budget: Int) -> Bool {
            for _ in 0..<budget {
                guard hits.count < limit, let child = nextChild() else { return true }
                if child.name.localizedStandardContains(request.query),
                   request.kind.includes(child.kind, name:child.name, ext:child.ext) {
                    if skip > 0 { skip -= 1 }
                    else { hits.append(SearchHit(node:child, ancestors:folders.map(\.node), volume:volume)) }
                }
                if child.isFolder { descend(into: child) }
            }
            return false
        }

        private mutating func nextChild() -> Node? {
            while !folders.isEmpty {
                if let child = folders[folders.count - 1].remainingChildren.popFirst() { return child }
                folders.removeLast()
            }
            return nil
        }

        private mutating func descend(into folder: Node) {
            // 搜索分片不能包含整层排序，否则单个大目录就能阻塞主线程数秒。
            if let children = folder.children, !children.isEmpty {
                folders.append(Folder(node: folder, remainingChildren: children[...]))
            }
        }
    }

    /// 跳到某个搜索结果：切卷 + 逐级下钻 + 选中
    func jump(to hit: SearchHit) {
        guard let volume = volumes.first(where: { $0.id == hit.volumeID && $0.root === hit.ancestors.first }) else { return }
        let request = currentSearchRequest
        guard cachedHits(for: request)?.contains(where: { $0.resultID == hit.resultID && $0.node === hit.node }) == true else { return }
        let previous = SearchReturn(request: request, text: searchText, scope: searchScopeOverride,
                                    pages: pageStarts, result: hit.resultID, screen: screen, volumeID: selectedVolumeID,
                                    path: path, columns: columnChain, forward: forwardStack, selection: selectedNodes,
                                    selectedIDs: selectedIDs, anchor: rangeAnchor)
        selectedVolumeID = volume.id
        enterBrowser()
        forwardStack = []
        path = Array(hit.ancestors.dropFirst())   // 落到所在文件夹
        columnChain = [hit.node]                  // 分栏里直接展开这一项
        selectOnly(hit.node)
        searchText = ""
        searchReturn = previous
        persistLocation()
    }

    // MARK: - 扫描

    func chooseVolumesToScan() {
        let panel = NSOpenPanel()
        panel.title = "选择要建立目录索引的硬盘"
        panel.message = "选中移动硬盘（或任意文件夹），只记录目录层级和文件名，不复制任何数据。当前索引深度：\(defaultDepth) 级。"
        panel.prompt = "开始扫描"
        panel.directoryURL = URL(fileURLWithPath: "/Volumes")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = false
        if panel.runModal() == .OK {
            guard confirmHeavyScan(depth: defaultDepth, target: "所选硬盘") else { return }
            for url in panel.urls { startScan(url: url, depth: defaultDepth) }
        }
    }

    /// 等用户选深度的请求（右键菜单 → 小面板）。菜单动作里只登记请求，不在菜单跟踪中改状态。
    struct DepthRequest: Identifiable {
        let id = UUID()
        var volume: Volume
    }

    @Published var depthRequest: DepthRequest?

    /// 从右键菜单调用：等这一轮菜单收起后再弹面板
    func promptScanDepth(for volume: Volume) {
        DispatchQueue.main.async { [weak self] in
            self?.depthRequest = DepthRequest(volume: volume)
        }
    }

    func rescan(_ volume: Volume, depth: Int? = nil, at newURL: URL? = nil, confirm: Bool = true,
                allowLegacyBinding: Bool = true) {
        let begin = { [weak self] in
            guard let self, let existing = self.volumes.first(where: { $0.id == volume.id }) else { return }
            if confirm, let depth, depth >= 6 {
                guard self.confirmHeavyScan(depth: depth, target: existing.name) else { return }
            }
            let previousURL = URL(fileURLWithPath: existing.path).standardizedFileURL
            let url = newURL?.standardizedFileURL ?? previousURL
            self.enqueueScan(url: url, depth: depth ?? existing.maxDepth, existing: existing,
                             changesScope: url.path != previousURL.path, allowLegacyBinding: allowLegacyBinding)
        }
        if allowLegacyBinding {
            // 单盘同步可能打开来源确认窗口，等菜单关闭后再显示。
            DispatchQueue.main.async { begin() }
        } else {
            begin()
        }
    }

    /// 深度很大的时候先问一句：会扫很久，但依然只读
    private func confirmHeavyScan(depth: Int, target: String) -> Bool {
        guard depth >= 6 else { return true }
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "确定用 \(depth) 级深度扫描吗？"
        alert.informativeText = """
        「\(target)」在 \(depth) 级深度下可能收录几十万个条目：扫描时间更长，索引文件也更大。

        整个过程只读取文件名、大小和修改时间，不会打开文件内容，也不会改动盘上的任何东西。
        单次扫描最多收录 \(Fmt.count(Scanner.maxNodes)) 项，超出会自动停下。
        """
        alert.addButton(withTitle: "继续扫描")
        alert.addButton(withTitle: "取消")
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// 把所有已挂载的硬盘按各自的范围和深度重扫一遍
    func syncAll() {
        let targets = volumes.filter { isMounted($0) }
        guard !targets.isEmpty else {
            errorMessage = "没有已挂载的硬盘。插上硬盘后再试。"
            return
        }
        let verified = targets.filter { volume in
            guard let identity = volume.sourceIdentity else { return false }
            return volume.scope == .device || identity.canIdentifyFolder
        }
        for volume in verified { rescan(volume, confirm: false, allowLegacyBinding: false) }
        if verified.count < targets.count {
            errorMessage = "有 \(targets.count - verified.count) 份旧索引需要先确认扫描来源。请对这些索引单独点「同步」，确认后再使用全部同步。"
        }
    }

    var lastSyncDate: Date? { volumes.map { $0.scannedAt }.max() }

    var lastSyncText: String {
        guard let date = lastSyncDate else { return "还没有同步过" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_Hans_CN")
        f.dateFormat = "yyyy/M/d HH:mm"
        let seconds = Date().timeIntervalSince(date)
        if seconds < 60 {
            return "刚刚 · \(f.string(from: date))"
        }
        let rel = RelativeDateTimeFormatter()
        rel.locale = Locale(identifier: "zh_Hans_CN")
        rel.unitsStyle = .short
        return "\(f.string(from: date))（\(rel.localizedString(for: date, relativeTo: Date()))）"
    }

    func startScan(url: URL, depth: Int? = nil, existingID: Volume.ID? = nil) {
        let existing = existingID.flatMap { id in volumes.first { $0.id == id } }
        guard existingID == nil || existing != nil else { return }
        let url = url.standardizedFileURL
        if let existing, url.path != URL(fileURLWithPath: existing.path).standardizedFileURL.path {
            errorMessage = "请通过索引菜单更改扫描范围。已保留原索引。"
            return
        }
        enqueueScan(url: url, depth: depth ?? defaultDepth, existing: existing,
                    changesScope: false, allowLegacyBinding: false)
    }

    private func enqueueScan(url: URL, depth: Int, existing: Volume?, changesScope: Bool, allowLegacyBinding: Bool) {
        guard backupStatus == nil else {
            errorMessage = "正在备份工作库，请等备份结束后再同步。"
            return
        }
        guard !writingSnapshot else {
            errorMessage = "正在保存索引，请稍后再同步。"
            return
        }
        guard !indexNeedsRecovery else {
            errorMessage = IndexStorage.StorageError.recoveryRequired.localizedDescription
            return
        }
        func sameRequest(_ job: ScanJob) -> Bool {
            if let existing { return job.existingID == existing.id }
            return job.isNew && job.url.path == url.path
        }
        guard activeScan.map(sameRequest) != true, !scanQueue.contains(where: sameRequest) else { return }

        let target = ScanTarget(at: url)
        let observed = existing == nil ? nil : IndexedSourceIdentity.probe(at: url)
        if let existing {
            guard target != nil else {
                errorMessage = "无法读取「\(existing.name)」的扫描位置。请检查挂载或访问权限。已保留原索引。"
                return
            }
            let scope: ScanScope = changesScope ? .device : existing.scope
            if let expected = existing.sourceIdentity,
               let observed, expected.conflicts(with: observed, for: scope) {
                errorMessage = "当前来源与「\(existing.name)」的原扫描来源不同。已保留原索引，可把当前位置添加为新索引。"
                return
            }
            let matches = existing.sourceIdentity.flatMap { expected in
                observed.map { expected.matches($0, for: scope) }
            } == true
            if !matches {
                // 已保存可靠身份时，来源无法确认也不能通过旧索引流程跳过校验。
                let hasSavedIdentity = existing.sourceIdentity.map { scope == .device || $0.canIdentifyFolder } == true
                guard !hasSavedIdentity, allowLegacyBinding else {
                    errorMessage = "无法确认「\(existing.name)」的扫描来源。已保留原索引。旧索引可通过单盘同步确认来源。"
                    return
                }
                guard confirmSourceBinding(existing, at: url) else { return }
            }
        }

        let levels = min(max(depth, Scanner.minDepth), Scanner.maxDepthLimit)
        scanQueue.append(ScanJob(url: url, depth: levels, existingID: existing?.id,
                                 existingRoot: existing.map { ObjectIdentifier($0.root) },
                                 target: target, sourceIdentity: observed, changesScope: changesScope))
        runNextScan()
    }

    private func confirmSourceBinding(_ volume: Volume, at url: URL) -> Bool {
        let alert = NSAlert()
        alert.messageText = "确认「\(volume.name)」的扫描来源？"
        alert.informativeText = "当前索引缺少足够的来源标识。确认已插入原硬盘并核对以下路径后，扫描成功才会更新这份索引。\n\n\(url.path)"
        alert.addButton(withTitle: "确认来源并同步")
        alert.addButton(withTitle: "取消")
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func runNextScan() {
        guard activeScan == nil, !scanQueue.isEmpty else { return }
        let job = scanQueue.removeFirst()
        activeScan = job
        scanState = ScanState(name: job.url.lastPathComponent, scanned: 0, volumeID: job.existingID)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                if let target = job.target, ScanTarget(at: job.url) != target {
                    throw Scanner.ScanError.sourceChanged(job.url.path)
                }
                let result = try Scanner.scanVolume(at: job.url, depth: job.depth, streamToDisk: true, isCancelled: { job.token.isCancelled }) { count in
                    DispatchQueue.main.async {
                        guard let self, self.activeScan?.id == job.id, !job.token.isCancelled,
                              var state = self.scanState else { return }
                        state.scanned = count
                        self.scanState = state
                    }
                }
                result.root.linkParents()
                let when = Date()
                Task { @MainActor [weak self] in
                    await self?.finishScan(job, result: result, date: when)
                }
            } catch {
                let suffix = job.isNew ? "" : "已保留上次索引。"
                let message = error.localizedDescription + suffix
                DispatchQueue.main.async {
                    guard let self, self.activeScan?.id == job.id else { return }
                    if !job.token.isCancelled { self.errorMessage = message }
                    self.completeScan()
                }
            }
        }
    }

    private func completeScan() {
        activeScan = nil
        scanState = nil
        runNextScan()
    }

    private func finishScan(_ job: ScanJob, result: Scanner.Result, date: Date) async {
        guard activeScan?.id == job.id else { return }
        defer { completeScan() }
        guard !job.token.isCancelled else { return }
        let url = job.url
        let existingID = job.existingID
        let index = existingID.flatMap { id in volumes.firstIndex { $0.id == id } }
        let previous = index.map { volumes[$0] }
        if !job.isNew {
            guard let previous, ObjectIdentifier(previous.root) == job.existingRoot else { return }
            guard job.target == ScanTarget(at: url), job.changesScope || previous.scope == result.scope else {
                errorMessage = "扫描来源已更换。已保留上次索引。"
                return
            }
            let savedSerial = previous.deviceSerial.trimmingCharacters(in: .whitespacesAndNewlines)
            let scannedSerial = result.device.serial.trimmingCharacters(in: .whitespacesAndNewlines)
            if !savedSerial.isEmpty, !scannedSerial.isEmpty, savedSerial.caseInsensitiveCompare(scannedSerial) != .orderedSame {
                errorMessage = "当前硬盘的序列号与上次扫描不同。已保留上次索引，可把当前位置添加为新索引。"
                return
            }
            if let expected = job.sourceIdentity {
                let scope: ScanScope = result.scope == .folder && !expected.canIdentifyFolder ? .device : result.scope
                guard let observed = result.sourceIdentity, expected.matches(observed, for: scope) else {
                    errorMessage = "扫描来源已更换或无法确认。已保留上次索引。"
                    return
                }
            }
        }
        let limitMessage = "「\(url.lastPathComponent)」收录条目已达到 \(Fmt.count(Scanner.maxNodes)) 项上限。建议降低扫描深度，或改选更具体的文件夹。"
        if !job.isNew, let unreadable = result.unreadablePath {
            errorMessage = "同步未完成，无法完整读取「\(unreadable)」。已保留上次索引。"
            return
        }
        if !job.isNew, result.hitLimit {
            errorMessage = limitMessage + "已保留上次索引。"
            return
        }

        let device = result.device

        let volume = Volume(id: existingID ?? UUID(),
                            name: url.lastPathComponent,
                            path: url.path,
                            scannedAt: date,
                            maxDepth: job.depth,
                            fileCount: result.fileCount,
                            folderCount: result.folderCount,
                            totalBytes: result.totalBytes,
                            capacity: result.capacity,
                            freeSpace: result.freeSpace,
                            scope: result.scope,
                            hostVolume: result.hostVolume,
                            sourceIdentity: result.sourceIdentity,
                            deviceModel: device.model,
                            deviceBus: device.bus,
                            deviceLocation: device.location,
                            deviceMedium: device.medium,
                            deviceSerial: device.serial,
                            fileSystem: device.fileSystem,
                            customName: previous?.customName ?? "",
                            root: result.root)

        var updated = volumes
        if let index {
            updated[index] = volume
        } else {
            updated.append(volume)
        }
        scanState?.saving = true
        scanState?.scanned = volume.itemCount
        do {
            try await writeSnapshot(updated, allowRecovery: false, importing: false)
        } catch {
            errorMessage = "索引保存失败：\(error.localizedDescription)"
            return
        }
        volumes = loadedIndex?.volumes ?? updated
        mountedIdentities.removeValue(forKey: url.path)
        sortVolumes()

        if job.isNew {
            selectedVolumeID = volume.id
            enterBrowser()
            path = []
            forwardStack = []
            columnChain = []
            clearSelection()
        } else if selectedVolumeID == volume.id {
            // 同步当前正在看的那块盘：尽量停在原来的文件夹
            let names = path.map { $0.name }
            path = job.changesScope ? [] : resolve(names: names, in: selectedVolume?.root ?? volume.root)
            forwardStack = []
            columnChain = []
            clearSelection()
            persistLocation()
        }
        refreshToken += 1

        if result.hitLimit {
            errorMessage = limitMessage
        } else if let unreadable = result.unreadablePath {
            errorMessage = "仅收录了可读取的条目，无法完整读取「\(unreadable)」。"
        }
    }

    /// 硬盘池里整盘排前面（已挂载优先），文件夹范围排后面
    private func sortVolumes() {
        volumes.sort { a, b in
            if a.isDevice != b.isDevice { return a.isDevice }
            let am = isMounted(a), bm = isMounted(b)
            if am != bm { return am }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    /// 后台按盘生成新快照。未更新的盘直接沿用，最后原子切换目录库。
    private func writeSnapshot(_ incoming: [Volume], allowRecovery: Bool, importing: Bool) async throws {
        guard let loadedIndex else { throw IndexStorage.StorageError.inaccessible }
        guard !writingSnapshot, backupStatus == nil, !importing || activeScan == nil else { throw IndexStorage.StorageError.busy }
        writingSnapshot = true
        defer { writingSnapshot = false }
        let existingRoots = Set(volumes.map { ObjectIdentifier($0.root) })
        // 只修复尚未发布的新树。原有根节点在浏览、搜索、编码之间共享，避免复制整个索引。
        let written = try await Task.detached(priority: .userInitiated) {
            for volume in incoming where importing && !existingRoots.contains(ObjectIdentifier(volume.root)) {
                if volume.root.total == 0 { volume.root.recomputeTotals() }
            }
            return try IndexStorage.write(incoming, from: loadedIndex, allowRecovery: allowRecovery)
        }.value
        self.loadedIndex = written
    }

    /// 导入结果落盘成功后再替换正在浏览的索引。
    func adoptImportedVolumes(_ incoming: [Volume], allowRecovery: Bool = false) async throws {
        try await writeSnapshot(incoming, allowRecovery: allowRecovery, importing: true)
        let previous = selectedVolume
        let previousPath = path.map(\.name)
        volumes = loadedIndex?.volumes ?? incoming
        sortVolumes()
        if !volumes.contains(where: { $0.id == selectedVolumeID }) {
            selectedVolumeID = volumes.first?.id
        }
        if selectedVolume?.root !== previous?.root || selectedVolume?.id != previous?.id {
            if let current = selectedVolume, previous?.id == current.id,
               previous?.scope == current.scope, previous?.path == current.path {
                path = resolve(names: previousPath, in: current.root)
            } else {
                path = []
            }
            forwardStack = []
            columnChain = []
            clearSelection()
        }
        refreshToken += 1
    }

    func removeVolume(_ volume: Volume) {
        let updated = volumes.filter { $0.id != volume.id }
        guard updated.count != volumes.count else { return }
        do {
            try writeIndex(updated)
        } catch {
            errorMessage = "移除索引失败：\(error.localizedDescription)"
            return
        }
        scanQueue.removeAll { $0.existingID == volume.id }
        if let activeScan, activeScan.existingID == volume.id { activeScan.token.cancel() }
        volumes = updated
        if selectedVolumeID == volume.id {
            selectedVolumeID = volumes.first?.id
            path = []
            forwardStack = []
            columnChain = []
            clearSelection()
        }
        refreshToken += 1
    }

    func renameVolume(_ volume: Volume, to newName: String) {
        guard let idx = volumes.firstIndex(where: { $0.id == volume.id }) else { return }
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmed == volumes[idx].name ? "" : trimmed
        guard name != volumes[idx].customName else { return }
        var updated = volumes
        updated[idx].customName = name
        do {
            try writeIndex(updated)
        } catch {
            errorMessage = "保存显示名称失败：\(error.localizedDescription)"
            return
        }
        volumes = updated
        refreshToken += 1
    }

    /// 弹窗重命名
    func promptRename(_ volume: Volume) {
        let alert = NSAlert()
        alert.messageText = volume.isDevice ? "重命名这块硬盘" : "重命名这个文件夹索引"
        alert.informativeText = "只改这个 App 里的显示名称，不会重命名硬盘本身。留空即恢复原名「\(volume.name)」。"
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")
        alert.alertStyle = .informational

        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.stringValue = volume.displayName
        field.placeholderString = volume.name
        field.font = .systemFont(ofSize: 13)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field

        if alert.runModal() == .alertFirstButtonReturn {
            renameVolume(volume, to: field.stringValue)
        }
    }
}
