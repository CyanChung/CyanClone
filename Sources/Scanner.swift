import Foundation

/// 深度受限的目录扫描器：**只读元数据**，从不打开、复制、修改、删除任何文件。
enum Scanner {

    /// 允许的索引深度范围
    static let minDepth = 1
    static let maxDepthLimit = 8

    /// 单次扫描最多收录的条目数，不含所选扫描根目录。
    static let maxNodes = 1_800_000

    /// 系统噪声目录，Finder 里也基本看不到，直接跳过
    static let skipNames: Set<String> = [
        ".Spotlight-V100", ".Trashes", ".fseventsd", ".TemporaryItems",
        ".DocumentRevisions-V100", ".com.apple.timemachine.donotpresent",
        ".vol", ".PKInstallSandboxManager", "System Volume Information",
        "$RECYCLE.BIN", ".ds_store"
    ]

    /// 工作库是本机生成的数据包，放在被扫描的硬盘上时也不能把其快照再次收录。
    private static func isLibrary(_ url: URL) -> Bool {
        let ext = url.pathExtension
        guard ext.utf8.count == 9, ext.caseInsensitiveCompare("cclibrary") == .orderedSame else { return false }
        return url.hasDirectoryPath || (try? url.resourceValues(forKeys:[.isDirectoryKey]))?.isDirectory == true
    }

    static let resourceKeys: Set<URLResourceKey> = [
        .isDirectoryKey, .isSymbolicLinkKey, .isPackageKey, .isRegularFileKey,
        .fileSizeKey, .totalFileSizeKey, .totalFileAllocatedSizeKey,
        .contentModificationDateKey, .nameKey
    ]

    static let volumeKeys: Set<URLResourceKey> = [
        .volumeURLKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey, .volumeNameKey
    ]

    struct Result {
        var root: Node
        var fileCount: Int
        var folderCount: Int
        var totalBytes: Int64
        var capacity: Int64
        var freeSpace: Int64?
        var scope: ScanScope
        var hostVolume: String
        var sourceIdentity: IndexedSourceIdentity?
        var hitLimit: Bool
        var unreadablePath: String?
        var device: DriveInfo.Snapshot
    }

    enum ScanError: LocalizedError {
        case sourceUnavailable(String)
        case sourceChanged(String)
        case sizeOverflow
        case cancelled

        var errorDescription: String? {
            switch self {
            case .sourceUnavailable(let path): return "无法读取扫描来源「\(path)」。请检查挂载状态和读取权限。"
            case .sourceChanged(let path): return "扫描来源「\(path)」在读取期间断开或已更换。"
            case .sizeOverflow: return "文件合计大小超过可记录范围，已停止扫描。"
            case .cancelled: return "扫描已取消。"
            }
        }
    }

    private final class Ctx {
        let nodeLimit: Int
        let isCancelled: () -> Bool
        var files = 0
        var folders = 0
        var bytes: Int64 = 0
        var tick = 0
        var nodes = 0
        var hitLimit = false
        var unreadablePath: String?
        var stagingName: String?

        init(nodeLimit: Int, isCancelled: @escaping () -> Bool) {
            self.nodeLimit = max(0, nodeLimit)
            self.isCancelled = isCancelled
        }

        /// 返回 false 表示已到收录上限
        func canAdd() -> Bool {
            if nodes >= nodeLimit {
                hitLimit = true
                return false
            }
            nodes += 1
            return true
        }

        func recordUnreadable(_ url: URL) {
            if unreadablePath == nil { unreadablePath = url.path }
        }

        func recordFile(_ size: Int64) throws {
            let sum = bytes.addingReportingOverflow(max(0, size))
            guard !sum.overflow else { throw ScanError.sizeOverflow }
            bytes = sum.partialValue
            files += 1
        }

        func checkCancellation() throws {
            if isCancelled() { throw ScanError.cancelled }
        }
    }

    /// - Parameters:
    ///   - url: 硬盘根或盘里某个文件夹
    ///   - depth: 索引层数，5 表示：根 → 一级 … → 五级（五级文件夹不再展开）
    ///   - streamToDisk: 逐条构建独立的工作库快照，扫描完成后只保留根节点
    ///   - progress: 每扫描约 400 个条目回调一次（累计数量）
    static func scanVolume(at url: URL,
                           depth: Int = 5,
                           nodeLimit: Int = maxNodes,
                           streamToDisk: Bool = false,
                           isCancelled: @escaping () -> Bool = { false },
                           progress: (Int) -> Void = { _ in }) throws -> Result {
        let levels = min(max(depth, minDepth), maxDepthLimit)
        let ctx = Ctx(nodeLimit: nodeLimit, isCancelled: isCancelled)
        try ctx.checkCancellation()

        let stdURL = URL(fileURLWithPath: url.standardizedFileURL.path)
        let fm = FileManager.default
        guard !stdURL.resolvingSymlinksInPath().pathComponents.dropLast().contains(where: {
                  $0.lowercased().hasSuffix(".cclibrary")
              }), !isLibrary(stdURL), let initial = try? fm.attributesOfItem(atPath: stdURL.path) else {
            throw ScanError.sourceUnavailable(stdURL.path)
        }
        let volValues = try? stdURL.resourceValues(forKeys: volumeKeys)
        let initialSourceIdentity = IndexedSourceIdentity.from(
            try? stdURL.resourceValues(forKeys: IndexedSourceIdentity.resourceKeys), attributes: initial)
        let volumeURL = volValues?.volume?.standardizedFileURL
        let isRoot: Bool = {
            if let volumeURL { return volumeURL.path == stdURL.path }
            // 兜底：直接挂在 /Volumes 下
            let parent = (stdURL.path as NSString).deletingLastPathComponent
            return parent == "/Volumes" || stdURL.path == "/"
        }()

        let capacity = isRoot ? Int64(volValues?.volumeTotalCapacity ?? 0) : 0
        let free = isRoot ? volValues?.volumeAvailableCapacity.map { Int64($0) } : nil
        let hostName = volValues?.volumeName ?? ""
        let device = DriveInfo.probe(path: stdURL.path)
        let scope: ScanScope = isRoot ? .device : .folder

        func scanRoot(_ writer: SnapshotBuilder.Writer?) throws -> Node {
            guard let node = try makeNode(url: stdURL, depth: 0, maxDepth: levels, attributes: initial,
                                          ctx: ctx, writer: writer, parentID: nil, progress: progress) else {
                throw ScanError.sourceUnavailable(stdURL.path)
            }
            return node
        }
        let root: Node
        if streamToDisk {
            let staging = fm.temporaryDirectory.appendingPathComponent("CyanScan-\(UUID().uuidString).sqlite")
            ctx.stagingName = staging.lastPathComponent
            do {
                try SnapshotBuilder.write(to: staging, isCancelled: isCancelled) { writer in
                    _ = try scanRoot(writer)
                    try ctx.checkCancellation()
                }
            } catch {
                try ctx.checkCancellation()
                throw error
            }
            do {
                root = try DiskSnapshot(url: staging, temporary: true).root()
            } catch {
                try? fm.removeItem(at: staging)
                throw error
            }
        } else {
            root = try scanRoot(nil)
        }
        try ctx.checkCancellation()
        // 基于独立 stat 结果校验来源，避免 URL 资源缓存掩盖拔盘或更换目录。
        guard let final = try? fm.attributesOfItem(atPath: stdURL.path),
              initial[.systemNumber] as? NSNumber == final[.systemNumber] as? NSNumber,
              initial[.systemFileNumber] as? NSNumber == final[.systemFileNumber] as? NSNumber,
              initial[.type] as? FileAttributeType == final[.type] as? FileAttributeType else {
            throw ScanError.sourceChanged(stdURL.path)
        }
        let finalURL = URL(fileURLWithPath: stdURL.path)
        let finalSourceIdentity = IndexedSourceIdentity.from(
            try? finalURL.resourceValues(forKeys: IndexedSourceIdentity.resourceKeys), attributes: final)
        if let initialSourceIdentity, let finalSourceIdentity,
           initialSourceIdentity.conflicts(with: finalSourceIdentity, for: scope) {
            throw ScanError.sourceChanged(stdURL.path)
        }
        return Result(root: root,
                      fileCount: ctx.files,
                      folderCount: ctx.folders,
                      totalBytes: ctx.bytes,
                      capacity: capacity,
                      freeSpace: free,
                      scope: scope,
                      hostVolume: hostName,
                      sourceIdentity: initialSourceIdentity == finalSourceIdentity ? initialSourceIdentity : nil,
                      hitLimit: ctx.hitLimit,
                      unreadablePath: ctx.unreadablePath,
                      device: device)
    }

    // MARK: - 单个条目

    private static func makeNode(url: URL,
                                 depth: Int,
                                 maxDepth: Int,
                                 attributes: [FileAttributeKey: Any]? = nil,
                                 ctx: Ctx,
                                 writer: SnapshotBuilder.Writer?,
                                 parentID: Int64?,
                                 progress: (Int) -> Void) throws -> Node? {
        try ctx.checkCancellation()
        func leaf(_ node: Node) throws -> Node {
            try writer?.append(node, parentID: parentID)
            return node
        }
        let ext = url.pathExtension.lowercased()
        let name = url.lastPathComponent
        let values = try? url.resourceValues(forKeys: resourceKeys)

        // 部分网络卷没有 URL 资源值，这时回退到文件系统属性。
        var attrs = attributes
        if attrs == nil, values?.isDirectory == nil || values?.isSymbolicLink == nil {
            attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        }
        let type = attrs?[.type] as? FileAttributeType
        guard let isDir = type.map({ $0 == .typeDirectory }) ?? values?.isDirectory,
              let isLink = type.map({ $0 == .typeSymbolicLink }) ?? values?.isSymbolicLink else {
            ctx.recordUnreadable(url)
            return nil
        }
        let mtime = (values?.contentModificationDate ?? attrs?[.modificationDate] as? Date ?? Date())
            .timeIntervalSince1970

        // 符号链接：只记名字，不跟随（避免循环和越界）
        if isLink {
            return try leaf(Node(name: name, kind: .symlink, mtime: mtime, ext: ext))
        }

        // 包（.app / .fcpbundle / .photoslibrary …）：Finder 里当作一个文件，
        // 但目录自身大小是 0 或 96 字节，必须递归累加真实大小，否则会显示 0 B。
        if isDir, values?.isPackage == true {
            let measured = measure(at: url, isCancelled: ctx.isCancelled)
            try ctx.checkCancellation()
            if !measured.complete { ctx.recordUnreadable(url) }
            try ctx.recordFile(measured.bytes)
            return try leaf(Node(name: name, kind: .file, size: measured.bytes, total: measured.bytes,
                                 partial: !measured.complete, mtime: mtime, ext: ext))
        }

        if !isDir {
            // 扫描那一刻读到的真实字节数
            let reported = values?.fileSize ?? values?.totalFileSize ?? values?.totalFileAllocatedSize
            var bytes = reported.map(Int64.init) ?? Node.unknownSize
            if bytes <= 0 {
                if attrs == nil { attrs = try? FileManager.default.attributesOfItem(atPath: url.path) }
                if let size = (attrs?[.size] as? NSNumber)?.int64Value { bytes = size }
                if attrs == nil { ctx.recordUnreadable(url) }
            }
            try ctx.recordFile(bytes)
            return try leaf(Node(name: name, kind: .file, size: bytes, total: bytes, mtime: mtime, ext: ext))
        }

        // 普通文件夹
        if depth > 0 { ctx.folders += 1 }
        let node = Node(name: name, kind: .folder, mtime: mtime, ext: ext)

        guard depth < maxDepth else {
            node.truncated = true
            node.partial = true
            return try leaf(node)
        }
        var listingFailed = false
        guard let entries = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: Array(resourceKeys),
            options: [.skipsSubdirectoryDescendants],
            errorHandler: { _, _ in listingFailed = true; return true }
        ) else {
            if depth == 0 { return nil }
            ctx.recordUnreadable(url)
            node.truncated = true
            node.partial = true
            return try leaf(node)
        }

        // 进入目录时先写父行，退出时回填统计与截断标志。子节点逐项释放。
        if writer != nil { node.children = [] }
        let folderID = try writer?.append(node, parentID: parentID)
        var children: [Node] = []
        var sum: Int64 = 0
        var partial = false

        // 逐项读取，达到上限时可以立即停止，并及时释放目录遍历中产生的临时对象。
        while true {
            try ctx.checkCancellation()
            let hasMore = try autoreleasepool {
                guard let entry = entries.nextObject() as? URL else { return false }
                let entryName = entry.lastPathComponent
                guard !skipNames.contains(entryName), !isLibrary(entry) else { return true }
                if let staging = ctx.stagingName, entryName.hasPrefix(staging) {
                    return true
                }
                guard ctx.canAdd() else {
                    node.truncated = true
                    partial = true
                    return false
                }
                guard let child = try makeNode(url: entry,
                                           depth: depth + 1,
                                           maxDepth: maxDepth,
                                           ctx: ctx,
                                           writer: writer,
                                           parentID: folderID,
                                           progress: progress) else {
                    ctx.nodes -= 1
                    partial = true
                    return true
                }
                if child.total > 0 { sum += child.total }
                if child.partial || child.total < 0 { partial = true }
                if writer == nil { children.append(child) }
                ctx.tick += 1
                if ctx.tick % 400 == 0 { progress(ctx.tick) }
                return true
            }
            if !hasMore { break }
        }
        if listingFailed {
            if depth == 0 { return nil }
            ctx.recordUnreadable(url)
            node.truncated = true
            partial = true
        }
        if let writer, let folderID {
            try writer.closeScannedFolder(folderID, partial: partial, truncated: node.truncated)
        } else {
            children.sort(by: Node.nameIsOrdered)
            node.setNameSortedChildren(children)
        }
        node.total = sum
        node.partial = partial
        return node
    }

    // MARK: - 实测一个目录的真实大小

    /// 递归实测一个目录的真实字节数与条目数（**只读元数据**，从不打开文件内容）。
    ///
    /// 索引按深度截断后，文件夹累加出来的 total 只是"已展开部分"，即下限（界面里显示成 `≥`）。
    /// 用户真正查看某个文件夹时用它换算出精确值，避免显示模糊的近似值。
    /// - Parameters:
    ///   - timeLimit: 超过这个秒数就收手（返回 complete = false），用于列表里成批实测时避免拖太久；
    ///                传 nil 表示走完为止（简介面板里单个查看时用）。
    /// - Returns: bytes 真实字节数；items 条目数；complete 是否完整走完（false 表示有子项读不了或超时）
    static func measure(at url: URL, timeLimit: TimeInterval? = nil,
                        isCancelled: () -> Bool = { false }) -> (bytes: Int64, items: Int, complete: Bool) {
        if isCancelled() { return (0, 0, false) }
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .isDirectoryKey]
        let deadline = timeLimit.map { Date().addingTimeInterval($0) }
        var failed = false
        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: Array(keys),
            options: [],                       // 包（.app 等）内部也要算进去
            errorHandler: { _, _ in failed = true; return true }
        ) else { return (0, 0, false) }

        var total: Int64 = 0
        var items = 0
        for case let item as URL in enumerator {
            if isLibrary(item) {
                enumerator.skipDescendants()
                continue
            }
            items += 1
            if items % 512 == 0 {
                if isCancelled() { return (total, items, false) }
                if let deadline, Date() >= deadline { return (total, items, false) }
                if items > 4_000_000 { return (total, items, false) }   // 极端情况收手
            }
            guard let values = try? item.resourceValues(forKeys: keys) else {
                failed = true
                continue
            }
            if values.isRegularFile == true {
                guard let size = values.fileSize else { failed = true; continue }
                let sum = total.addingReportingOverflow(Int64(size))
                guard !sum.overflow else { return (total, items, false) }
                total = sum.partialValue
            }
        }
        return (total, items, !failed)
    }

}
