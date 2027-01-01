import Foundation

// MARK: - 节点类型

enum NodeKind: String, Codable {
    case folder
    case file
    case symlink
}

// MARK: - 目录节点

final class Node: Identifiable, Codable, Hashable {
    let id: UUID
    var name: String
    var kind: NodeKind
    var size: Int64            // 自身大小（文件才有）
    var total: Int64           // 子树总大小：扫描时累加出来的真实字节数
    var partial: Bool          // 子树里还有没展开的部分，total 只是下限
    var mtime: TimeInterval    // 1970 起算
    var ext: String            // 小写扩展名
    var truncated: Bool        // 已达到索引深度 / 无权限，未展开子项
    // 新工作库的节点不持有全部后代。兼容旧树和扫描器，数据库节点只在请求时读取一层。
    var snapshot: DiskSnapshot?
    var rowID: Int64 = 0
    var indexedChildCount = 0
    var indexedFiles: Int64?
    var hasIndexedChildren = false
    private var materializedChildren: [Node]? {
        didSet { childrenOrder = nil }
    }
    var children: [Node]? {
        get {
            guard let snapshot else { return materializedChildren }
            guard hasIndexedChildren else { return nil }
            return snapshot.children(of: self)
        }
        set { materializedChildren = newValue }
        _modify {
            precondition(snapshot == nil, "工作库快照不能原地修改")
            yield &materializedChildren
        }
    }
    // 内存树由父持有子，磁盘节点由子保留祖先路径；缓存只持有弱引用。
    private weak var treeParent: Node?
    private var diskParent: Node?
    var parent: Node? {
        get { diskParent ?? treeParent }
        set {
            if snapshot != nil { diskParent = newValue } else { treeParent = newValue }
        }
    }
    private var childrenOrder: (key: SortKey, ascending: Bool)?
    var hasNameSortedChildren: Bool { childrenOrder?.key == .name && childrenOrder?.ascending == true }

    /// 没读到大小（连 stat 都失败）时用它，显示为 "--"，避免误报成 0
    static let unknownSize: Int64 = -1

    init(id: UUID = UUID(),
         name: String,
         kind: NodeKind,
         size: Int64 = 0,
         total: Int64 = 0,
         partial: Bool = false,
         mtime: TimeInterval = 0,
         ext: String = "",
         truncated: Bool = false,
         children: [Node]? = nil) {
        self.id = id
        self.name = name
        self.kind = kind
        self.size = size
        self.total = total
        self.partial = partial
        self.mtime = mtime
        self.ext = ext
        self.truncated = truncated
        self.materializedChildren = children
    }

    enum CodingKeys: String, CodingKey {
        case id, name, kind, size, total, partial, mtime, ext, truncated, children
    }

    // 兼容旧索引：缺字段时给默认值
    required init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        kind = try c.decode(NodeKind.self, forKey: .kind)
        size = try c.decodeIfPresent(Int64.self, forKey: .size) ?? 0
        total = try c.decodeIfPresent(Int64.self, forKey: .total) ?? size
        partial = try c.decodeIfPresent(Bool.self, forKey: .partial) ?? false
        mtime = try c.decodeIfPresent(TimeInterval.self, forKey: .mtime) ?? 0
        ext = try c.decodeIfPresent(String.self, forKey: .ext) ?? ""
        truncated = try c.decodeIfPresent(Bool.self, forKey: .truncated) ?? false
        materializedChildren = try c.decodeIfPresent([Node].self, forKey: .children)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(kind, forKey: .kind)
        // 旧版解码器已为缺省字段提供这些默认值。
        if size != 0 { try c.encode(size, forKey: .size) }
        if total != size { try c.encode(total, forKey: .total) }
        if partial { try c.encode(partial, forKey: .partial) }
        try c.encode(mtime, forKey: .mtime)
        if !ext.isEmpty { try c.encode(ext, forKey: .ext) }
        if truncated { try c.encode(truncated, forKey: .truncated) }
        try c.encodeIfPresent(children, forKey: .children)
    }

    var isFolder: Bool { kind == .folder }
    var isHiddenName: Bool { name.hasPrefix(".") }
    var childCount: Int { snapshot == nil ? materializedChildren?.count ?? 0 : indexedChildCount }
    var hasChildrenList: Bool { snapshot == nil ? materializedChildren != nil : hasIndexedChildren }
    var date: Date { Date(timeIntervalSince1970: mtime) }

    var kindName: String { KindName.describe(node: self) }

    static func == (lhs: Node, rhs: Node) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    /// 重建父指针（解码之后必须调用）
    func linkParents() {
        guard snapshot == nil else { return }
        guard let children else { return }
        for child in children {
            child.parent = self
            child.linkParents()
        }
    }

    func itemCount() -> Int {
        var n = 0
        guard let children else { return 0 }
        for c in children {
            n += 1
            if c.isFolder { n += c.itemCount() }
        }
        return n
    }

    /// 旧索引没有子树大小，用已记录的文件大小重新累加
    @discardableResult
    func recomputeTotals() -> (Int64, Bool) {
        guard snapshot == nil else { return (total, partial) }
        switch kind {
        case .file:
            total = size
            return (size, size < 0)
        case .symlink:
            total = 0
            return (0, false)
        case .folder:
            var sum: Int64 = 0
            var incomplete = truncated || partial
            for child in children ?? [] {
                let (childTotal, childIncomplete) = child.recomputeTotals()
                let addition = sum.addingReportingOverflow(max(0, childTotal))
                sum = addition.overflow ? .max : addition.partialValue
                incomplete = incomplete || childIncomplete || addition.overflow
            }
            total = sum
            partial = incomplete
            return (sum, incomplete)
        }
    }

    /// 从自己往上数到硬盘根（不含根），用于拼路径
    func chainToRoot() -> [Node] {
        var nodes: [Node] = []
        var cur: Node? = self
        while let c = cur, c.parent != nil {
            nodes.insert(c, at: 0)
            cur = c.parent
        }
        return nodes
    }

    // MARK: 排序

    private static let nameLocale = Locale(identifier: "zh_Hans_CN")

    static func nameIsOrdered(_ a: Node, _ b: Node) -> Bool {
        nameIsOrdered(a.name, b.name)
    }

    static func nameIsOrdered(_ a: String, _ b: String) -> Bool {
        let r = a.compare(b,
                              options: [.caseInsensitive, .numeric, .widthInsensitive, .forcedOrdering],
                              locale: nameLocale)
        if r == .orderedSame { return a < b }
        return r == .orderedAscending
    }

    static func compare(_ a: Node, _ b: Node, key: SortKey, ascending: Bool) -> Bool {
        // 降序交换比较顺序，确保相同排序值不会排在自身之前。
        let (a, b) = ascending ? (a, b) : (b, a)
        switch key {
        case .name:
            return nameIsOrdered(a, b)
        case .date:
            return a.mtime == b.mtime ? nameIsOrdered(a, b) : a.mtime < b.mtime
        case .size:
            return a.total == b.total ? nameIsOrdered(a, b) : a.total < b.total
        case .kind:
            let ka = a.isFolder ? "0" : a.ext
            let kb = b.isFolder ? "0" : b.ext
            return ka == kb ? nameIsOrdered(a, b) : ka < kb
        }
    }

    func setNameSortedChildren(_ children: [Node]) {
        self.children = children
        childrenOrder = (.name, true)
    }

    /// 已发布的目录树是只读快照，后台打包也会遍历它。其他排序由浏览缓存持有。
    func orderedChildren(key: SortKey, ascending: Bool) -> [Node] {
        if childCount > 1, childrenOrder?.key != key || childrenOrder?.ascending != ascending {
            return (children ?? []).sorted { Node.compare($0, $1, key: key, ascending: ascending) }
        }
        return children ?? []
    }
}

enum SortKey: String, CaseIterable, Identifiable {
    case name, date, size, kind
    var id: String { rawValue }
    var title: String {
        switch self {
        case .name: return "名称"
        case .date: return "修改日期"
        case .size: return "大小"
        case .kind: return "种类"
        }
    }
}

enum ViewMode: String, CaseIterable, Identifiable {
    case list, column, icon
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .list: return "list.bullet"
        case .column: return "rectangle.split.3x1"
        case .icon: return "square.grid.2x2"
        }
    }
    var title: String {
        switch self {
        case .list: return "列表"
        case .column: return "分栏"
        case .icon: return "图标"
        }
    }
}

/// 索引的范围：整块硬盘，还是盘里的某个文件夹
enum ScanScope: String, Codable {
    case device
    case folder

    var title: String {
        switch self {
        case .device: return "整盘"
        case .folder: return "文件夹"
        }
    }
}

/// 当前在哪个页面
enum Screen: String {
    case pool
    case browser
}

// MARK: - 硬盘档案

/// 卷 UUID 不随挂载路径变动；只在文件系统支持持久对象 ID 时保存目录的 inode。
struct IndexedSourceIdentity: Codable, Equatable {
    let volumeUUID: String
    let rootFileID: UInt64?

    var canIdentifyFolder: Bool { rootFileID.map { $0 > 0 } == true }

    func matches(_ other: Self, for scope: ScanScope) -> Bool {
        guard !volumeUUID.isEmpty, volumeUUID.caseInsensitiveCompare(other.volumeUUID) == .orderedSame else {
            return false
        }
        return scope == .device || (canIdentifyFolder && rootFileID == other.rootFileID)
    }

    func conflicts(with other: Self, for scope: ScanScope) -> Bool {
        guard !volumeUUID.isEmpty, !other.volumeUUID.isEmpty else { return false }
        if volumeUUID.caseInsensitiveCompare(other.volumeUUID) != .orderedSame { return true }
        return scope == .folder && canIdentifyFolder && other.canIdentifyFolder && rootFileID != other.rootFileID
    }

    static let resourceKeys: Set<URLResourceKey> = [.volumeUUIDStringKey, .volumeSupportsPersistentIDsKey]

    static func probe(at url: URL) -> Self? {
        let freshURL = URL(fileURLWithPath: url.standardizedFileURL.path)
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: freshURL.path) else { return nil }
        return from(try? freshURL.resourceValues(forKeys: resourceKeys), attributes: attributes)
    }

    static func from(_ values: URLResourceValues?, attributes: [FileAttributeKey: Any]) -> Self? {
        guard let uuid = values?.volumeUUIDString, !uuid.isEmpty,
              attributes[.type] as? FileAttributeType != .typeSymbolicLink else { return nil }
        // st_ino 与 ATTR_CMN_FILEID 等价；仅对声明支持跨挂载持久 ID 的卷使用。
        let fileID = values?.volumeSupportsPersistentIDs == true
            ? (attributes[.systemFileNumber] as? NSNumber)?.uint64Value : nil
        return Self(volumeUUID: uuid, rootFileID: fileID == 0 ? nil : fileID)
    }
}

struct Volume: Identifiable, Codable {
    var id = UUID()
    var name: String
    var path: String
    var scannedAt: Date
    var maxDepth: Int
    var fileCount: Int
    var folderCount: Int
    var totalBytes: Int64       // 索引到的字节总和
    var capacity: Int64 = 0     // 扫描时读到的卷容量（0 = 未知；文件夹范围不记）
    var freeSpace: Int64? = nil // 缺少记录与确实已满（0 字节）必须分开
    var scope: ScanScope = .device
    var hostVolume: String = ""  // 文件夹范围时，所在的卷名
    var sourceIdentity: IndexedSourceIdentity? = nil
    // 硬件信息（扫描时探测，拔盘后仍保留）
    var deviceModel: String = ""
    var deviceBus: String = ""
    var deviceLocation: String = ""
    var deviceMedium: String = ""
    var deviceSerial: String = ""
    var fileSystem: String = ""
    /// 用户自定义的显示名称（只影响 App 内显示）
    var customName: String = ""
    var root: Node

    var itemCount: Int { fileCount + folderCount }

    var scannedText: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_Hans_CN")
        f.dateFormat = "yyyy/MM/dd HH:mm"
        return f.string(from: scannedAt)
    }

    var deviceCapacity: Int64? { isDevice && capacity > 0 ? capacity : nil }
    var capacityText: String? { deviceCapacity.map(Fmt.bytes) }

    var depthText: String { "\(maxDepth) 级" }

    var isDevice: Bool { scope == .device }

    /// 界面上一律用这个（自定义名优先）
    var displayName: String {
        let trimmed = customName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? name : trimmed
    }

    var hasCustomName: Bool {
        !customName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var isVirtualDevice: Bool {
        deviceBus == "Virtual Interface" || deviceModel == "Apple Disk Image"
    }

    /// 型号 · 总线 · 文件系统
    var deviceSummary: String {
        if isVirtualDevice {
            return fileSystem.isEmpty ? "磁盘映像" : "磁盘映像 · \(fileSystem)"
        }
        var parts: [String] = []
        if !deviceModel.isEmpty { parts.append(deviceModel) }
        let busLabel = DriveInfo.busLabel(deviceBus, isVirtual: false)
        if !busLabel.isEmpty { parts.append(busLabel) }
        if !fileSystem.isEmpty { parts.append(fileSystem) }
        return parts.isEmpty ? "" : parts.joined(separator: " · ")
    }

    /// 卡片副标题：整盘说容量，文件夹说位置
    var scopeText: String {
        switch scope {
        case .device:
            return capacity > 0 ? "共 \(Fmt.bytes(capacity))" : "容量未知"
        case .folder:
            return hostVolume.isEmpty ? path : "位于 \(hostVolume)"
        }
    }
}

extension Volume {
    enum Keys: String, CodingKey {
        case id, name, path, scannedAt, maxDepth, fileCount, folderCount, totalBytes, capacity, freeSpace, scope, hostVolume, sourceIdentity,
             deviceModel, deviceBus, deviceLocation, deviceMedium, deviceSerial, fileSystem, customName, root
    }

    init(from decoder: Decoder) throws {
        try self.init(from: decoder, metadataOnly: false)
    }

    private init(from decoder: Decoder, metadataOnly: Bool) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        path = try c.decode(String.self, forKey: .path)
        scannedAt = try c.decode(Date.self, forKey: .scannedAt)
        maxDepth = try c.decodeIfPresent(Int.self, forKey: .maxDepth) ?? 3
        fileCount = try c.decodeIfPresent(Int.self, forKey: .fileCount) ?? 0
        folderCount = try c.decodeIfPresent(Int.self, forKey: .folderCount) ?? 0
        totalBytes = try c.decodeIfPresent(Int64.self, forKey: .totalBytes) ?? 0
        capacity = try c.decodeIfPresent(Int64.self, forKey: .capacity) ?? 0
        freeSpace = try c.decodeIfPresent(Int64.self, forKey: .freeSpace)
        scope = try c.decodeIfPresent(ScanScope.self, forKey: .scope) ?? .device
        hostVolume = try c.decodeIfPresent(String.self, forKey: .hostVolume) ?? ""
        sourceIdentity = try c.decodeIfPresent(IndexedSourceIdentity.self, forKey: .sourceIdentity)
        deviceModel = try c.decodeIfPresent(String.self, forKey: .deviceModel) ?? ""
        deviceBus = try c.decodeIfPresent(String.self, forKey: .deviceBus) ?? ""
        deviceLocation = try c.decodeIfPresent(String.self, forKey: .deviceLocation) ?? ""
        deviceMedium = try c.decodeIfPresent(String.self, forKey: .deviceMedium) ?? ""
        deviceSerial = try c.decodeIfPresent(String.self, forKey: .deviceSerial) ?? ""
        fileSystem = try c.decodeIfPresent(String.self, forKey: .fileSystem) ?? ""
        customName = try c.decodeIfPresent(String.self, forKey: .customName) ?? ""
        if metadataOnly {
            root = Node(name: name, kind: .folder)
        } else {
            root = try c.decode(Node.self, forKey: .root)
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try encodeMetadata(to: &c)
        try c.encode(root, forKey: .root)
    }

    private func encodeMetadata(to c: inout KeyedEncodingContainer<Keys>) throws {
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(path, forKey: .path)
        try c.encode(scannedAt, forKey: .scannedAt)
        try c.encode(maxDepth, forKey: .maxDepth)
        try c.encode(fileCount, forKey: .fileCount)
        try c.encode(folderCount, forKey: .folderCount)
        try c.encode(totalBytes, forKey: .totalBytes)
        try c.encode(capacity, forKey: .capacity)
        try c.encodeIfPresent(freeSpace, forKey: .freeSpace)
        try c.encode(scope, forKey: .scope)
        try c.encode(hostVolume, forKey: .hostVolume)
        try c.encodeIfPresent(sourceIdentity, forKey: .sourceIdentity)
        try c.encode(deviceModel, forKey: .deviceModel)
        try c.encode(deviceBus, forKey: .deviceBus)
        try c.encode(deviceLocation, forKey: .deviceLocation)
        try c.encode(deviceMedium, forKey: .deviceMedium)
        try c.encode(deviceSerial, forKey: .deviceSerial)
        try c.encode(fileSystem, forKey: .fileSystem)
        try c.encode(customName, forKey: .customName)
    }

    /// SQLite 数据包将硬盘属性与目录节点分开保存，属性仍使用旧索引的字段定义。
    struct PackageMetadata: Codable {
        private let volume: Volume

        init(_ volume: Volume) {
            self.volume = volume
        }

        init(from decoder: Decoder) throws {
            volume = try Volume(from: decoder, metadataOnly: true)
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: Keys.self)
            try volume.encodeMetadata(to: &container)
        }

        func restoring(root: Node) -> Volume {
            var restored = volume
            restored.root = root
            return restored
        }
    }
}

/// 硬盘池历史快照。只保存聚合数据，不把目录树复制一份，避免历史记录随数据规模线性膨胀。
struct ScanHistoryEntry: Identifiable, Codable, Hashable {
    static let limit = 24
    static let directoryLimit = 12
    var id: UUID = UUID()
    var volumeID: UUID
    var scannedAt: Date
    var totalBytes: Int64
    var fileCount: Int
    var folderCount: Int
    var capacity: Int64
    /// 只记录一级目录的已索引字节。未入选、未展开和旧版缺测均不代表 0。
    var directories: [String: Int64]?

    init(_ volume: Volume) {
        volumeID = volume.id
        scannedAt = volume.scannedAt
        totalBytes = volume.totalBytes
        fileCount = volume.fileCount
        folderCount = volume.folderCount
        capacity = volume.capacity
        directories = Self.largestDirectories(in: volume)
    }

    private static func largestDirectories(in volume: Volume) -> [String: Int64] {
        let root = volume.root
        if root.total == 0, volume.totalBytes > 0 { root.recomputeTotals() }
        // 浏览期间的额外实测可能已经改变旧目录树，不能充当扫描时的分项。
        guard root.total == volume.totalBytes else { return [:] }
        var ranked: [(name: String, bytes: Int64)] = []
        func consider(_ name: String, _ bytes: Int64) {
            if ranked.count == directoryLimit, let last = ranked.last,
               bytes < last.bytes || (bytes == last.bytes && name >= last.name) { return }
            let index = ranked.firstIndex { bytes > $0.bytes || (bytes == $0.bytes && name < $0.name) }
            ranked.insert((name, bytes), at: index ?? ranked.count)
            if ranked.count > directoryLimit { ranked.removeLast() }
        }
        if let snapshot = root.snapshot {
            do { try snapshot.forEachMeasuredFolder(in:root, consider) }
            catch { snapshot.report(error); return [:] }
        } else {
            for node in root.children ?? [] where node.isFolder && !node.truncated {
                let bytes = node.total
                guard bytes > 0 || (bytes == 0 && !node.partial && node.hasChildrenList) else { continue }
                consider(node.name, bytes)
            }
        }
        return Dictionary(ranked.map { ($0.name, $0.bytes) }, uniquingKeysWith: max)
    }

    private static func comparable(_ old: Volume, _ new: Volume) -> Bool {
        guard old.scope == new.scope, old.maxDepth == new.maxDepth else { return false }
        if !old.deviceSerial.isEmpty, !new.deviceSerial.isEmpty,
           old.deviceSerial.caseInsensitiveCompare(new.deviceSerial) != .orderedSame { return false }
        if let a = old.sourceIdentity, let b = new.sourceIdentity {
            if a.conflicts(with: b, for: old.scope) { return false }
            if a.matches(b, for: old.scope) { return true }
        }
        return old.path == new.path
    }

    /// 打开旧索引时补基线。之后只有扫描时间或内容更新才增加记录，界面和 CLI 共用。
    static func reconciled(_ history: [Self], with volumes: [Volume], replacing previous: [Volume] = []) -> [Self] {
        let grouped = Dictionary(grouping: history, by: \.volumeID)
        let old = Dictionary(uniqueKeysWithValues: previous.map { ($0.id, $0) })
        var result: [Self] = []
        for volume in volumes {
            var entries = grouped[volume.id] ?? []
            if let before = old[volume.id], !comparable(before, volume) { entries.removeAll() }
            entries.removeAll { $0.scannedAt > volume.scannedAt }
            entries.sort { $0.scannedAt < $1.scannedAt }
            if let last = entries.last, last.scannedAt == volume.scannedAt,
               last.totalBytes == volume.totalBytes, last.fileCount == volume.fileCount,
               last.folderCount == volume.folderCount, last.capacity == volume.capacity {
                // v1.33 历史中只有最新一条有对应目录树，保留旧记录原有的缺测状态。
                if last.directories == nil {
                    entries[entries.count - 1].directories = largestDirectories(in: volume)
                }
            } else {
                entries.removeAll { $0.scannedAt == volume.scannedAt }
                entries.append(Self(volume))
            }
            result.append(contentsOf: entries.suffix(limit))
        }
        return result
    }
}

struct LibraryFile: Codable {
    var version: Int = 2
    var volumes: [Volume] = []
    var scanHistory: [ScanHistoryEntry] = []

    init(version: Int = 2,
         volumes: [Volume] = [],
         scanHistory: [ScanHistoryEntry] = []) {
        self.version = version
        self.volumes = volumes
        self.scanHistory = scanHistory
    }

    private enum CodingKeys: String, CodingKey {
        case version, volumes, scanHistory
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(Int.self, forKey: .version)
        guard version == 1 || version == 2 else {
            throw DecodingError.dataCorruptedError(forKey: .version, in: container, debugDescription: "不支持的索引版本")
        }
        volumes = try container.decode([Volume].self, forKey: .volumes)
        // 兼容 v1/v2 的旧 index.json：缺失历史字段时再由存储层补基线。
        scanHistory = try container.decodeIfPresent([ScanHistoryEntry].self, forKey: .scanHistory) ?? []
        try validate()
    }

    /// 读写执行同一校验，避免导入损坏的统计数据后覆盖可用索引。
    func validate() throws {
        var ids = Set<UUID>()
        var bytes: Int64 = 0, capacity: Int64 = 0
        var items = 0
        for volume in volumes {
            guard ids.insert(volume.id).inserted,
                  volume.fileCount >= 0, volume.folderCount >= 0,
                  volume.fileCount <= Int.max - volume.folderCount, volume.itemCount <= Int.max - items,
                  volume.totalBytes >= 0, volume.totalBytes <= Int64.max - bytes,
                  volume.capacity >= 0, volume.capacity <= Int64.max - capacity, (volume.freeSpace ?? 0) >= 0 else {
                throw DecodingError.dataCorrupted(.init(codingPath: [CodingKeys.volumes], debugDescription: "重复的索引标识或无效的统计数据"))
            }
            items += volume.itemCount
            bytes += volume.totalBytes
            capacity += volume.capacity
        }
        var snapshots = Set<UUID>()
        for entry in scanHistory {
            guard snapshots.insert(entry.id).inserted,
                  entry.totalBytes >= 0, entry.capacity >= 0,
                  entry.fileCount >= 0, entry.folderCount >= 0, entry.fileCount <= Int.max - entry.folderCount,
                  (entry.directories?.count ?? 0) <= ScanHistoryEntry.directoryLimit,
                  entry.directories?.values.allSatisfy({ $0 >= 0 && $0 <= entry.totalBytes }) != false else {
                throw DecodingError.dataCorrupted(.init(codingPath: [CodingKeys.scanHistory], debugDescription: "无效的扫描历史"))
            }
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(version, forKey: .version)
        try container.encode(volumes, forKey: .volumes)
        if !scanHistory.isEmpty {
            try container.encode(scanHistory, forKey: .scanHistory)
        }
    }
}
