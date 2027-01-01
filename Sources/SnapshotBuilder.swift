import Darwin
import Foundation
import SQLite3

/// 每卷生成一份不可变快照。工作库只在整个文件校验、提交成功后才发布它。
enum SnapshotBuilder {
    typealias Database = CyanSQLitePackage.Database
    typealias Statement = CyanSQLitePackage.Statement
    static let applicationID = 1_129_922_899
    static let version = 1

    private final class ScanCancellation {
        let isCancelled: () -> Bool
        init(_ isCancelled: @escaping () -> Bool) { self.isCancelled = isCancelled }
    }

    static func write(_ root: Node, to url: URL) throws {
        try write(to: url) { writer in
            func walk(_ node: Node, _ parent: Int64?) throws {
                let id = try writer.append(node, parentID: parent)
                for child in node.children ?? [] { try walk(child, id) }
            }
            try walk(root, nil)
        }
    }

    /// 扫描树和数据包行流经过同一套校验与统计。禁止覆盖已有文件，失败时只移除本次新建的文件。
    static func write(to url: URL, isCancelled: (() -> Bool)? = nil, _ feed: (Writer) throws -> Void) throws {
        let fd = try url.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { throw CocoaError(.fileWriteInvalidFileName) }
            return open(path, O_CREAT | O_WRONLY | O_EXCL | O_NOFOLLOW, 0o600)
        }
        guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        close(fd)
        do {
            let db = try Database(url, flags: SQLITE_OPEN_READWRITE)
            // 文件枚举结束后仍可能长时间构建排序及搜索索引，继续响应扫描取消。
            let token = isCancelled.map(ScanCancellation.init)
            if let token {
                sqlite3_progress_handler(db.handle, 4096, { pointer in
                    guard let pointer else { return 0 }
                    return Unmanaged<ScanCancellation>.fromOpaque(pointer).takeUnretainedValue().isCancelled() ? 1 : 0
                }, Unmanaged.passUnretained(token).toOpaque())
            }
            defer {
                sqlite3_progress_handler(db.handle, 0, nil, nil)
                withExtendedLifetime(token) {}
            }
            try db.execute("""
                PRAGMA journal_mode=DELETE;
                PRAGMA synchronous=FULL;
                PRAGMA temp_store=FILE;
                PRAGMA cache_size=-16384;
                BEGIN IMMEDIATE;
                PRAGMA application_id=\(applicationID);
                PRAGMA user_version=\(version);
                CREATE TABLE nodes(
                    id INTEGER PRIMARY KEY CHECK(id > 0),
                    parent_id INTEGER CHECK(parent_id > 0 AND parent_id < id),
                    uuid BLOB NOT NULL UNIQUE CHECK(length(uuid)=16),
                    name TEXT NOT NULL,
                    kind TEXT NOT NULL CHECK(kind IN ('file','folder','symlink')),
                    size INTEGER NOT NULL CHECK(size >= -1),
                    total INTEGER NOT NULL CHECK(total >= -1),
                    flags INTEGER NOT NULL CHECK(flags BETWEEN 0 AND 7),
                    mtime REAL NOT NULL,
                    file_ext TEXT NOT NULL,
                    child_count INTEGER NOT NULL DEFAULT 0,
                    file_count INTEGER NOT NULL,
                    sort_rank INTEGER NOT NULL
                ) STRICT;
                CREATE TEMP TABLE unordered(id INTEGER PRIMARY KEY);
                """)
            let writer = try Writer(db)
            try feed(writer)
            try writer.finish()
            try Task.checkCancellation()
            try IndexSearch.build(db.handle)
            try Task.checkCancellation()
            try db.execute("COMMIT")
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    /// 只持有尚未结束的父目录及其上一项。通过先序编号校验层级，离开目录时向父目录汇总。
    final class Writer {
        private struct Folder {
            let id: Int64
            let sourceTotal: Int64
            let sorted: Bool
            var children: Int64 = 0
            var files: Int64 = 0
            var bytes: Int64 = 0
            var partial: Bool
            var previous: String?
            var outOfOrder = false

            mutating func accumulate(_ total: Int64, files count: Int64, incomplete: Bool) throws {
                let increase = bytes.addingReportingOverflow(max(0, total))
                guard !increase.overflow else { throw CyanPackage.PackageError.corrupt }
                bytes = increase.partialValue
                files += count
                partial = partial || incomplete || total < 0
            }
        }

        private let db: Database
        private let insert: Statement
        private let closeFolder: Statement
        private let markUnordered: Statement
        private var ancestors = [Folder]()
        private var nextID: Int64 = 1
        private var recoverTotals = false

        fileprivate init(_ db: Database) throws {
            self.db = db
            insert = try db.prepare("""
                INSERT INTO nodes(id,parent_id,uuid,name,kind,size,total,flags,mtime,file_ext,file_count,sort_rank)
                VALUES(?,?,?,?,?,?,?,?,?,?,?,?)
                """)
            closeFolder = try db.prepare("""
                UPDATE nodes SET child_count=?, file_count=?, total=?, flags=flags | ? WHERE id=?
                """)
            markUnordered = try db.prepare("INSERT INTO temp.unordered VALUES(?)")
        }

        @discardableResult
        func append(_ node: Node, parentID: Int64?) throws -> Int64 {
            guard nextID < Int64.max, node.size >= Node.unknownSize, node.total >= Node.unknownSize,
                  node.kind != .folder || node.total >= 0,
                  node.isFolder || !node.hasChildrenList else { throw CyanPackage.PackageError.corrupt }
            if nextID.isMultiple(of: 4096) { try Task.checkCancellation() }
            var rank: Int64 = 0
            if let parentID {
                while !ancestors.isEmpty && ancestors.last?.id != parentID { try popFolder() }
                guard !ancestors.isEmpty, ancestors.count <= CyanSQLitePackage.maximumTreeDepth else {
                    throw CyanPackage.PackageError.corrupt
                }
                let index = ancestors.count - 1
                rank = ancestors[index].children
                ancestors[index].children += 1
                if !ancestors[index].sorted && !ancestors[index].outOfOrder {
                    if let previous = ancestors[index].previous, Node.nameIsOrdered(node.name, previous) {
                        ancestors[index].outOfOrder = true
                    }
                    ancestors[index].previous = node.name
                }
            } else {
                guard nextID == 1 else { throw CyanPackage.PackageError.corrupt }
                recoverTotals = node.total == 0
            }

            let id = nextID
            nextID += 1
            let files: Int64 = node.kind == .file ? 1 : 0
            let total = recoverTotals && node.kind == .file ? node.size : node.total
            let flags: Int64 = (node.partial ? 1 : 0) | (node.truncated ? 2 : 0) | (node.hasChildrenList ? 4 : 0)
            try insert.bind(id, at: 1)
            if let parentID { try insert.bind(parentID, at: 2) } else { try insert.bindNull(at: 2) }
            try insert.bind(node.id, at: 3)
            try insert.bind(node.name, at: 4)
            try insert.bind(node.kind.rawValue, at: 5)
            try insert.bind(node.size, at: 6)
            try insert.bind(total, at: 7)
            try insert.bind(flags, at: 8)
            try insert.bind(node.mtime, at: 9)
            try insert.bind(node.ext, at: 10)
            try insert.bind(files, at: 11)
            try insert.bind(rank, at: 12)
            try insert.run()
            if node.hasChildrenList {
                ancestors.append(Folder(id: id, sourceTotal: total, sorted: node.hasNameSortedChildren,
                                        partial: node.partial || node.truncated))
            } else if !ancestors.isEmpty {
                try ancestors[ancestors.count - 1].accumulate(total, files: files, incomplete: node.partial || node.truncated)
            }
            return id
        }

        /// 先序扫描时，读到最后一个子项后才能知道是否发生了权限错误或超限。
        func closeScannedFolder(_ id: Int64, partial: Bool, truncated: Bool) throws {
            guard ancestors.last?.id == id else { throw CyanPackage.PackageError.corrupt }
            try popFolder(scanFlags: (partial ? 1 : 0) | (truncated ? 2 : 0))
        }

        private func popFolder(scanFlags: Int64 = 0) throws {
            let done = ancestors.removeLast()
            let total = recoverTotals ? done.bytes : done.sourceTotal
            try closeFolder.bind(done.children, at: 1)
            try closeFolder.bind(done.files, at: 2)
            try closeFolder.bind(total, at: 3)
            try closeFolder.bind(scanFlags | (recoverTotals && done.partial ? 1 : 0), at: 4)
            try closeFolder.bind(done.id, at: 5)
            try closeFolder.run()
            if done.outOfOrder {
                try markUnordered.bind(done.id, at: 1)
                try markUnordered.run()
            }
            if !ancestors.isEmpty {
                try ancestors[ancestors.count - 1].accumulate(total, files: done.files,
                                                           incomplete: done.partial || scanFlags != 0)
            }
        }

        fileprivate func finish() throws {
            guard nextID > 1 else { throw CyanPackage.PackageError.corrupt }
            while !ancestors.isEmpty { try popFolder() }
            try db.execute("CREATE INDEX by_parent ON nodes(parent_id,id)")
            try correctOrder()
            try db.execute("""
                DROP TABLE temp.unordered;
                CREATE INDEX by_rank ON nodes(parent_id,sort_rank);
                CREATE INDEX visible_rank ON nodes(parent_id,sort_rank) WHERE name NOT GLOB '.*';
                """)
        }

        // 扫描器已有正确的自然顺序。仅对旧包中乱序的目录重新排名，一次只读一层的名字和行号。
        private func correctOrder() throws {
            let pending = try db.prepare("SELECT id FROM temp.unordered")
            let siblings = try db.prepare("SELECT id,name FROM nodes WHERE parent_id=? ORDER BY id")
            let update = try db.prepare("UPDATE nodes SET sort_rank=? WHERE id=?")
            while try pending.next() {
                try Task.checkCancellation()
                try siblings.bind(pending.integer(0), at: 1)
                var items = [(id: Int64, name: String)]()
                while try siblings.next() { items.append((try siblings.integer(0), try siblings.text(1))) }
                try siblings.reset()
                items.sort { Node.nameIsOrdered($0.name, $1.name) }
                for (rank, item) in items.enumerated() {
                    try update.bind(Int64(rank), at: 1)
                    try update.bind(item.id, at: 2)
                    try update.run()
                }
            }
        }
    }
}
