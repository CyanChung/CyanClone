import Foundation
import Darwin
import SQLite3

enum StoreFailure: LocalizedError {
    case invalid, newerVersion, sql(String)
    var errorDescription: String? {
        switch self {
        case .invalid: return "索引文件缺失、格式异常或版本不兼容。"
        case .newerVersion: return "这个工作库由更高版本的 Cyan Clone 创建。请更新应用后再打开，现有数据已保留。"
        case .sql(let detail): return "本机数据库读写失败（\(detail)）。"
        }
    }
}

/// 用于目录库和只读快照。连接由语句持有，确保语句释放之前不会关闭。
final class StoreDB {
    let db: OpaquePointer
    init(_ url: URL, create: Bool = false) throws {
        var connection: OpaquePointer?
        let mode = create ? SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE : SQLITE_OPEN_READONLY | SQLITE_OPEN_URI
        // SQLite 的 NOFOLLOW 也会拒绝 macOS 的 /var、/tmp。只解析父目录，末级文件仍禁止链接。
        guard let parent = realpath(url.deletingLastPathComponent().path, nil) else {
            throw NSError(domain:NSPOSIXErrorDomain, code:Int(errno))
        }
        defer { free(parent) }
        let file = URL(fileURLWithPath:String(cString:parent), isDirectory:true)
            .appendingPathComponent(url.lastPathComponent, isDirectory:false)
        let path = create ? file.path : file.absoluteString + "?immutable=1"
        let result = sqlite3_open_v2(path, &connection, mode | SQLITE_OPEN_FULLMUTEX | SQLITE_OPEN_NOFOLLOW, nil)
        guard result == SQLITE_OK, let connection else {
            if let connection { sqlite3_close_v2(connection) }
            throw StoreFailure.sql(String(cString: sqlite3_errstr(result)))
        }
        db = connection
        try execute("PRAGMA trusted_schema=OFF; PRAGMA cache_size=-512;")
    }
    deinit { sqlite3_close_v2(db) }

    func error() -> StoreFailure { .sql(String(cString: sqlite3_errmsg(db))) }
    func execute(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw error() }
    }

    func query(_ sql: String, _ values: [Int64] = []) throws -> StoreRows {
        let rows = try StoreRows(self, sql)
        for (i, value) in values.enumerated() {
            guard sqlite3_bind_int64(rows.stmt, Int32(i+1), value) == SQLITE_OK else { throw error() }
        }
        return rows
    }
    func number(_ sql: String, _ values: [Int64] = []) throws -> Int64 {
        let row = try query(sql, values)
        guard try row.next() else { throw StoreFailure.invalid }
        return try row.integer(0)
    }
}

final class StoreRows {
    let store: StoreDB
    let stmt: OpaquePointer
    init(_ db: StoreDB, _ sql: String) throws {
        store = db
        var p: OpaquePointer?
        guard sqlite3_prepare_v2(db.db, sql, -1, &p, nil) == SQLITE_OK, let p else { throw db.error() }
        stmt = p
    }
    deinit { sqlite3_finalize(stmt) }
    func next() throws -> Bool {
        switch sqlite3_step(stmt) {
        case SQLITE_ROW: return true
        case SQLITE_DONE: return false
        default: throw store.error()
        }
    }
    func integer(_ i: Int32) throws -> Int64 {
        guard sqlite3_column_type(stmt, i) == SQLITE_INTEGER else { throw StoreFailure.invalid }
        return sqlite3_column_int64(stmt, i)
    }
    func text(_ i: Int32) throws -> String {
        guard sqlite3_column_type(stmt, i) == SQLITE_TEXT, let p = sqlite3_column_text(stmt, i),
              let value = String(bytes: UnsafeBufferPointer(start:p, count:Int(sqlite3_column_bytes(stmt, i))),
                                 encoding: .utf8) else { throw StoreFailure.invalid }
        return value
    }
    func data(_ i: Int32) throws -> Data {
        guard sqlite3_column_type(stmt, i) == SQLITE_BLOB, let p = sqlite3_column_blob(stmt, i) else {
            throw StoreFailure.invalid
        }
        return Data(bytes:p, count:Int(sqlite3_column_bytes(stmt, i)))
    }
    func put(_ data: Data, _ index: Int32) throws {
        let rc = data.withUnsafeBytes {
            sqlite3_bind_blob64(stmt, index, $0.baseAddress, UInt64($0.count),
                                unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        }
        guard rc == SQLITE_OK else { throw store.error() }
    }
}

/// 每块盘只读一个已完成的版本。保留读租约，其他进程同步或清理时仍可继续浏览。
final class DiskSnapshot: @unchecked Sendable {
    let url: URL
    let temporary: Bool
    fileprivate let connection: StoreDB
    private let lease: Int32
    private let lock = NSLock()
    private let identities = NSMapTable<NSNumber, Node>.strongToWeakObjects()
    private var warned = false
    static let readFailed = Notification.Name("CyanCloneSnapshotReadFailed")
    private static let fields = "id,uuid,name,kind,size,total,flags,mtime,file_ext,child_count,file_count"

    init(url: URL, temporary: Bool = false) throws {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw StoreFailure.invalid }
        do {
            guard flock(fd, LOCK_SH | LOCK_NB) == 0 else { throw StoreFailure.invalid }
            let db = try StoreDB(url)
            guard try db.number("PRAGMA application_id") == 1129922899 else { throw StoreFailure.invalid }
            let version = try db.number("PRAGMA user_version")
            guard version <= 1 else { throw StoreFailure.newerVersion }
            guard version == 1 else { throw StoreFailure.invalid }
            self.url = url
            self.temporary = temporary
            lease = fd
            connection = db
        } catch {
            close(fd)
            throw error
        }
    }
    deinit {
        if temporary { try? FileManager.default.removeItem(at: url) }
        close(lease)
    }

    func root() throws -> Node {
        let result = try node(1, parent: nil)
        // 旧库中扫描入口可能是符号链接或单文件。保留原类型，不跟随链接，也不允许叶子挂子项。
        guard result.isFolder || (!result.hasChildrenList && result.childCount == 0) else { throw StoreFailure.invalid }
        return result
    }
    private func decoded(_ row: StoreRows, parent: Node?) throws -> Node {
        let id = try row.integer(0)
        let key = NSNumber(value: id)
        return try lock.withLock {
            if let existing = identities.object(forKey: key) { return existing }
            let flags = try row.integer(6)
            guard id > 0, (0...7).contains(flags), let kind = NodeKind(rawValue: try row.text(3)),
                  sqlite3_column_bytes(row.stmt,1) == 16, let p = sqlite3_column_blob(row.stmt,1) else {
                throw StoreFailure.invalid
            }
            let uuid = UUID(uuid: p.loadUnaligned(as: uuid_t.self))
            let count = try row.integer(9), files = try row.integer(10)
            guard count >= 0, files >= 0, count <= Int64(Int32.max), count == 0 || (kind == .folder && flags & 4 != 0)
                  else { throw StoreFailure.invalid }
            let item = Node(id: uuid, name: try row.text(2), kind: kind, size: try row.integer(4),
                            total: try row.integer(5), partial: flags & 1 != 0,
                            mtime: sqlite3_column_double(row.stmt,7), ext: try row.text(8), truncated: flags & 2 != 0)
            item.rowID = id
            item.indexedChildCount = Int(count)
            item.indexedFiles = files
            item.hasIndexedChildren = flags & 4 != 0
            item.snapshot = self
            item.parent = parent
            identities.setObject(item, forKey:key)
            return item
        }
    }
    func node(_ id: Int64, parent: Node?) throws -> Node {
        if let item = lock.withLock({ identities.object(forKey: NSNumber(value:id)) }) { return item }
        let rows = try connection.query("SELECT \(Self.fields),parent_id FROM nodes WHERE id=?", [id])
        guard try rows.next() else { throw StoreFailure.invalid }
        if let parent {
            guard parent.snapshot === self, try rows.integer(11) == parent.rowID else { throw StoreFailure.invalid }
        } else if id != 1 || sqlite3_column_type(rows.stmt,11) != SQLITE_NULL { throw StoreFailure.invalid }
        return try decoded(rows, parent:parent)
    }
    func ancestors(of id: Int64, root: Node) throws -> [Node] {
        guard root.snapshot === self, id > 1 else { throw StoreFailure.invalid }
        var ancestors: [Int64] = []
        var current = id
        while current != 1 {
            let parent = try connection.number("SELECT parent_id FROM nodes WHERE id=?", [current])
            guard parent >= 1, parent < current, ancestors.count < 256 else { throw StoreFailure.invalid }
            ancestors.append(parent)
            current = parent
        }
        var result = [root]
        for key in ancestors.reversed().dropFirst() {
            result.append(try node(key, parent: result.last))
        }
        return result
    }

    func report(_ error: Error) {
        let first = lock.withLock {
            if warned { return false }
            warned = true
            return true
        }
        guard first else { return }
        let detail = error.localizedDescription
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: Self.readFailed, object: detail)
        }
    }

    func children(of folder: Node, clause: String = "ORDER BY id", arguments: [Int64] = []) -> [Node] {
        do {
            let rows = try connection.query("SELECT \(Self.fields) FROM nodes WHERE parent_id=? \(clause)",
                                            [folder.rowID] + arguments)
            var result: [Node] = []
            while try rows.next() { result.append(try decoded(rows, parent:folder)) }
            return result
        } catch { report(error); return [] }
    }

    /// 一页只发出一条主键查询。IN 返回的顺序不固定，按给定行号恢复浏览顺序。
    fileprivate func page(_ ids: [Int64], in folder: Node) -> [Node] {
        do {
            let parameters = Array(repeating:"?", count:ids.count).joined(separator:",")
            let rows = try connection.query("SELECT \(Self.fields),parent_id FROM nodes WHERE id IN (\(parameters))", ids)
            var nodes = [Int64:Node](minimumCapacity:ids.count)
            while try rows.next() {
                guard try rows.integer(11) == folder.rowID else { throw StoreFailure.invalid }
                let node = try decoded(rows, parent:folder)
                nodes[node.rowID] = node
            }
            guard nodes.count == ids.count else { throw StoreFailure.invalid }
            return ids.compactMap { nodes[$0] }
        } catch { report(error); return [] }
    }

    /// 扫描历史只需要已知大小的一级目录。逐行比较名称，避免展开百万个根目录节点。
    func forEachMeasuredFolder(in root: Node, _ visit: (String, Int64) -> Void) throws {
        let rows = try connection.query("""
            SELECT name,total FROM nodes WHERE parent_id=? AND kind='folder'
            AND (flags & 2)=0 AND (total>0 OR (total=0 AND (flags & 5)=4))
            """, [root.rowID])
        while try rows.next() { visit(try rows.text(0), try rows.integer(1)) }
    }

    func child(named name: String, of folder: Node) -> Node? {
        do {
            let rows = try connection.query("SELECT \(Self.fields) FROM nodes WHERE parent_id=? AND kind='folder'",
                                             [folder.rowID])
            while try rows.next() {
                if try rows.text(2) == name { return try decoded(rows, parent:folder) }
            }
        } catch { report(error) }
        return nil
    }
}

/// 普通目录延用原有缓存，大目录绑定只读快照，最多保留最近的八页。
struct BrowserNodes: RandomAccessCollection, ExpressibleByArrayLiteral {
    typealias Index = Int
    private let rows: [Node]
    private let pages: DirectoryPages?
    init(arrayLiteral elements: Node...) { self.init(elements) }
    init(_ nodes: [Node]) { rows = nodes; pages = nil }
    init(_ pages: DirectoryPages) { rows = []; self.pages = pages }
    var startIndex: Int { 0 }
    var endIndex: Int { pages?.count ?? rows.count }
    subscript(index: Int) -> Node { pages?[index] ?? rows[index] }
    var isPaged: Bool { pages != nil }
    var isSorting: Bool { pages?.sortTask != nil }
    func index(of node: Node) -> Int? {
        if let pages { return pages.index(of: node) }
        return rows.firstIndex { $0.id == node.id }
    }
}

/// 使用 1.39 已有的自然名称序号打破平局。排序表只存行号和反查位置，不创建整层 Node。
struct DirectoryOrder: Sendable {
    private var ids: [Int64] = []
    private var positions: [Int32]
    private var totals: [Int64] = []
    private var ranks: [Int32] = []

    /// 单独的只读连接在后台扫描和排序，以免占用界面分页的连接。
    static func read(snapshot: DiskSnapshot, folderID: Int64, key: SortKey,
                     showHidden: Bool, children: Int, visible: Int) async throws -> DirectoryOrder {
        try Task.checkCancellation()
        let db = try StoreDB(snapshot.url)
        defer { withExtendedLifetime(snapshot) {} }
        sqlite3_progress_handler(db.db, 1024, { _ in Task.isCancelled ? 1 : 0 }, nil)
        let filter = showHidden ? "" : "AND name NOT GLOB '.*'"
        let field = key == .size ? "total" : "mtime"
        let rows = try db.query("""
            SELECT id,sort_rank,\(field) FROM nodes WHERE parent_id=? \(filter)
            ORDER BY \(field),sort_rank
            """, [folderID])
        var order = DirectoryOrder(positions:Array(repeating:-1, count:children))
        order.ids.reserveCapacity(visible)
        if key == .size {
            order.totals.reserveCapacity(visible)
            order.ranks.reserveCapacity(visible)
        }
        while try rows.next() {
            let rank = Int(try rows.integer(1))
            guard order.positions.indices.contains(rank), order.positions[rank] == -1,
                  order.ids.count < visible else { throw StoreFailure.invalid }
            order.positions[rank] = Int32(order.ids.count)
            order.ids.append(try rows.integer(0))
            if key == .size {
                order.totals.append(try rows.integer(2))
                order.ranks.append(Int32(rank))
            }
        }
        try Task.checkCancellation()
        guard order.ids.count == visible else { throw StoreFailure.invalid }
        return order
    }

    // 只重排实测大小已变的目录。removed 记录原位置，inserted 记录新位置与所对应的原位置。
    private var measurements: [Int:Int64] = [:]
    private var removed: [Int] = []
    private var inserted: [(position:Int, original:Int)] = []
    private var moved: [Int:Int] = [:]

    private func lowerBound(_ count: Int, _ before: (Int) -> Bool) -> Int {
        var low = 0, high = count
        while low < high {
            let mid = low + (high - low) / 2
            if before(mid) { low = mid + 1 } else { high = mid }
        }
        return low
    }

    mutating func updateSizes(_ changes: [Int:Int64]) {
        guard !totals.isEmpty, !changes.isEmpty else { return }
        for (rank, bytes) in changes where positions.indices.contains(rank) && positions[rank] >= 0 {
            let original = Int(positions[rank])
            measurements[original] = bytes == totals[original] ? nil : bytes
        }
        removed = measurements.keys.sorted()
        inserted.removeAll(keepingCapacity:true)
        moved.removeAll(keepingCapacity:true)
        let sorted = measurements.sorted {
            $0.value == $1.value ? ranks[$0.key] < ranks[$1.key] : $0.value < $1.value
        }
        for (original, bytes) in sorted {
            let boundary = lowerBound(ids.count) {
                totals[$0] == bytes ? ranks[$0] < ranks[original] : totals[$0] < bytes
            }
            let skipped = lowerBound(removed.count) { removed[$0] < boundary }
            let position = boundary - skipped + inserted.count
            inserted.append((position, original))
            moved[original] = position
        }
    }

    func position(of rank: Int) -> Int? {
        guard positions.indices.contains(rank), positions[rank] >= 0 else { return nil }
        let original = Int(positions[rank])
        if let changed = moved[original] { return changed }
        let compact = original - lowerBound(removed.count) { removed[$0] < original }
        return compact + lowerBound(inserted.count) { inserted[$0].position - $0 <= compact }
    }

    func row(at index: Int) -> Int64 {
        let offset = lowerBound(inserted.count) { inserted[$0].position < index }
        if offset < inserted.count, inserted[offset].position == index {
            return ids[inserted[offset].original]
        }
        let compact = index - offset
        let skipped = lowerBound(removed.count) { removed[$0] - $0 <= compact }
        return ids[compact + skipped]
    }
}

/// 分栏、图标与未展开的列表共用页缓存。行高固定，拖选可跨多页。
final class DirectoryPages {
    let folder: Node
    let count: Int
    let showHidden: Bool
    let ascending: Bool
    let key: SortKey
    var sortTask: Task<Void, Never>?
    private var order: DirectoryOrder?
    private let db: DiskSnapshot
    private let filter: String
    private var cache: [Int:[Node]] = [:]
    private var recency: [Int] = []
    private let length = 256

    init(folder: Node, db: DiskSnapshot, showHidden: Bool, ascending: Bool, key: SortKey = .name) throws {
        self.folder = folder
        self.db = db
        self.key = key
        self.showHidden = showHidden
        self.ascending = ascending
        filter = showHidden ? "" : "AND name NOT GLOB '.*'"
        if showHidden { count = folder.childCount }
        else {
            count = Int(try db.connection.number("SELECT COUNT(*) FROM nodes WHERE parent_id=? \(filter)", [folder.rowID]))
        }
    }

    deinit { sortTask?.cancel() }

    func install(_ sorted: DirectoryOrder, measured: [(id:Int64, bytes:Int64)]) {
        order = sorted
        cache.removeAll()
        recency.removeAll()
        updateSizes(measured)
    }

    func updateSizes(_ measured: [(id:Int64, bytes:Int64)]) {
        guard key == .size, order != nil, !measured.isEmpty else { return }
        do {
            var changes: [Int:Int64] = [:]
            for (id, bytes) in measured {
                let rank = try db.connection.number("SELECT sort_rank FROM nodes WHERE id=?", [id])
                changes[Int(rank)] = bytes
            }
            order?.updateSizes(changes)
            cache.removeAll()
            recency.removeAll()
        } catch { db.report(error) }
    }

    func index(of node: Node) -> Int? {
        guard node.parent === folder, showHidden || !node.isHiddenName else { return nil }
        do {
            let rank = try db.connection.number("SELECT sort_rank FROM nodes WHERE id=?", [node.rowID])
            if let order {
                guard let offset = order.position(of:Int(rank)) else { return nil }
                return ascending ? offset : count - 1 - offset
            }
            let n = try count == folder.childCount ? rank : db.connection.number(
                "SELECT COUNT(*) FROM nodes WHERE parent_id=? \(filter) AND sort_rank < ?", [folder.rowID,rank])
            let offset = ascending ? Int(n) : count - 1 - Int(n)
            return (0..<count).contains(offset) ? offset : nil
        } catch { db.report(error); return nil }
    }

    subscript(index: Int) -> Node {
        let start = index / length * length
        if recency.last != start {
            recency.removeAll { $0 == start }
            recency.append(start)
            if recency.count > 8 { cache.removeValue(forKey:recency.removeFirst()) }
        }
        if cache[start] == nil {
            let direction = ascending ? "ASC" : "DESC"
            let rows: [Node]
            if let order {
                let ids = (start..<min(start + length, count)).map { order.row(at:ascending ? $0 : count - 1 - $0) }
                rows = db.page(ids, in:folder)
            } else if count == folder.childCount {
                let rank = ascending ? start : count - 1 - start
                rows = db.children(of: folder, clause: "AND sort_rank \(ascending ? ">=" : "<=") ? ORDER BY sort_rank \(direction) LIMIT ?",
                                   arguments: [Int64(rank),Int64(length)])
            } else {
                rows = db.children(of:folder, clause:"\(filter) ORDER BY sort_rank \(direction) LIMIT ? OFFSET ?",
                                   arguments:[Int64(length),Int64(start)])
            }
            cache[start] = rows
        }
        guard let page = cache[start], page.indices.contains(index - start) else {
            db.report(StoreFailure.invalid)
            return Node(name:"索引读取失败", kind:.file, size:Node.unknownSize, partial:true)
        }
        return page[index - start]
    }
}
