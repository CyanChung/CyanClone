import Darwin
import Foundation
import SQLite3

/// 单文件 .cyan 容器。SQLite 中按目录的先序排列节点，导入时只需维护祖先栈。
enum CyanSQLitePackage {
    static let magic = Data("SQLite format 3\0".utf8)

    private static let applicationID: Int64 = 0x4359414E  // CYAN
    private static let version: Int64 = 2
    // 兼顾旧树的递归处理和新版的流式导入，统一限制异常深度。
    static let maximumTreeDepth = 256

    static func write(_ package: CyanPackage, to url: URL, replacingExisting: Bool = true) throws -> Int {
        let fm = FileManager.default
        let staging = url.deletingLastPathComponent()
            .appendingPathComponent(".cyan-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false,
                               attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: staging) }
        let temporary = staging.appendingPathComponent("snapshot")
        try writeDatabase(package, to: temporary)
        let size = try temporary.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0

        // 数据库和日志关闭后再发布，同一文件系统内的更名不会暴露半成品。
        try temporary.withUnsafeFileSystemRepresentation { source in
            try url.withUnsafeFileSystemRepresentation { destination in
                guard let source, let destination else {
                    throw CocoaError(.fileWriteInvalidFileName)
                }
                let result = replacingExisting
                    ? Darwin.rename(source, destination)
                    : Darwin.renamex_np(source, destination, UInt32(RENAME_EXCL))
                guard result == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
            }
        }
        return size
    }

    private static func writeDatabase(_ package: CyanPackage, to url: URL) throws {
        let db = try Database(url, flags: SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE)
        try db.execute("""
            PRAGMA journal_mode = DELETE;
            PRAGMA foreign_keys = ON;
            BEGIN IMMEDIATE;
            PRAGMA application_id = \(applicationID);
            PRAGMA user_version = \(version);
            CREATE TABLE package (
                id INTEGER PRIMARY KEY CHECK (id = 1),
                app_version TEXT NOT NULL,
                exported_at REAL NOT NULL,
                host_name TEXT NOT NULL,
                volume_count INTEGER NOT NULL CHECK (volume_count >= 0)
            ) STRICT;
            CREATE TABLE volumes (
                position INTEGER PRIMARY KEY CHECK (position >= 0),
                metadata BLOB NOT NULL,
                node_count INTEGER NOT NULL CHECK (node_count > 0)
            ) STRICT;
            CREATE TABLE nodes (
                id INTEGER PRIMARY KEY CHECK (id > 0),
                volume_position INTEGER NOT NULL REFERENCES volumes(position),
                parent_id INTEGER REFERENCES nodes(id) CHECK (parent_id < id),
                uuid BLOB NOT NULL CHECK (length(uuid) = 16),
                name TEXT NOT NULL,
                kind TEXT NOT NULL CHECK (kind IN ('folder', 'file', 'symlink')),
                size INTEGER NOT NULL,
                total INTEGER NOT NULL,
                flags INTEGER NOT NULL CHECK (flags BETWEEN 0 AND 7),
                mtime REAL NOT NULL,
                file_ext TEXT NOT NULL
            ) STRICT;
            """)
        let header = try db.prepare("INSERT INTO package VALUES (1, ?, ?, ?, ?)")
        try header.bind(package.appVersion, at: 1)
        try header.bind(package.exportedAt.timeIntervalSinceReferenceDate, at: 2)
        try header.bind(package.hostName, at: 3)
        try header.bind(Int64(package.volumes.count), at: 4)
        try header.run()

        let encoder = JSONEncoder()
        let insertVolume = try db.prepare("INSERT INTO volumes VALUES (?, ?, 1)")
        let updateCount = try db.prepare("UPDATE volumes SET node_count = ? WHERE position = ?")
        let insertNode = try db.prepare("INSERT INTO nodes VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)")
        var nextID: Int64 = 1

        for (position, volume) in package.volumes.enumerated() {
            let position = Int64(position)
            try insertVolume.bind(position, at: 1)
            try insertVolume.bind(encoder.encode(Volume.PackageMetadata(volume)), at: 2)
            try insertVolume.run()
            let firstID = nextID
            if let snapshot = volume.root.snapshot {
                try copySnapshot(snapshot, volume: position, nextID: &nextID, insert: insertNode)
            } else {
                try writeNode(volume.root, volume: position, parentID: nil, depth: 0, nextID: &nextID, insert: insertNode)
            }
            try updateCount.bind(nextID - firstID, at: 1)
            try updateCount.bind(position, at: 2)
            try updateCount.run()
        }
        try db.execute("COMMIT")
    }

    // 快照各自从 1 开始编号，数据包内各盘合用连续编号。按先序复制，父编号同步平移。
    private static func copySnapshot(_ snapshot: DiskSnapshot, volume: Int64,
                                     nextID: inout Int64, insert: Statement) throws {
        let source = try Database(snapshot.url, flags: SQLITE_OPEN_READONLY)
        try source.execute("PRAGMA trusted_schema = OFF; BEGIN;")
        let rows = try source.prepare("""
            SELECT id, parent_id, uuid, name, kind, size, total, flags, mtime, file_ext
            FROM main.nodes ORDER BY id
            """)
        let offset = nextID - 1
        while try rows.next() {
            let id = try rows.integer(0)
            guard nextID < Int64.max, id == nextID - offset else { throw CyanPackage.PackageError.corrupt }
            if id.isMultiple(of: 4096) { try Task.checkCancellation() }
            try insert.bind(nextID, at: 1)
            try insert.bind(volume, at: 2)
            if id == 1 {
                guard rows.isNull(1) else { throw CyanPackage.PackageError.corrupt }
                try insert.bindNull(at: 3)
            } else {
                let parent = try rows.integer(1)
                guard parent > 0, parent < id else { throw CyanPackage.PackageError.corrupt }
                try insert.bind(parent + offset, at: 3)
            }
            // 节点字段类型完全一致。SQLite 直接传递值，不构造 Swift 子树或访问浏览缓存。
            for column in Int32(2)...9 {
                try insert.bindValue(from: rows, column: column, at: column + 2)
            }
            try insert.run()
            nextID += 1
        }
        guard nextID - offset > 1 else { throw CyanPackage.PackageError.corrupt }
    }

    private static func writeNode(_ node: Node, volume: Int64, parentID: Int64?, depth: Int,
                                  nextID: inout Int64, insert: Statement) throws {
        guard depth <= maximumTreeDepth, nextID < Int64.max,
              node.isFolder || node.children == nil else { throw CyanPackage.PackageError.corrupt }
        let id = nextID
        nextID += 1
        var flags: Int64 = 0
        if node.partial { flags |= 1 }
        if node.truncated { flags |= 2 }
        if node.children != nil { flags |= 4 }

        try insert.bind(id, at: 1)
        try insert.bind(volume, at: 2)
        if let parentID { try insert.bind(parentID, at: 3) } else { try insert.bindNull(at: 3) }
        try insert.bind(node.id, at: 4)
        try insert.bind(node.name, at: 5)
        try insert.bind(node.kind.rawValue, at: 6)
        try insert.bind(node.size, at: 7)
        try insert.bind(node.total, at: 8)
        try insert.bind(flags, at: 9)
        try insert.bind(node.mtime, at: 10)
        try insert.bind(node.ext, at: 11)
        try insert.run()

        for child in node.children ?? [] {
            try writeNode(child, volume: volume, parentID: id, depth: depth + 1, nextID: &nextID, insert: insert)
        }
    }

    static func read(from url: URL) throws -> CyanPackage {
        let db = try Database(url, flags: SQLITE_OPEN_READONLY)
        try db.execute("PRAGMA trusted_schema = OFF; BEGIN;")
        guard try db.integer("PRAGMA application_id") == applicationID else {
            throw CyanPackage.PackageError.notACyanFile
        }
        let documentVersion = try db.integer("PRAGMA user_version")
        guard documentVersion <= version else {
            throw CyanPackage.PackageError.unsupportedVersion(Int(documentVersion))
        }
        guard documentVersion == version,
              try db.integer("""
                  SELECT COUNT(*) FROM main.sqlite_schema
                  WHERE name IN ('package', 'volumes', 'nodes') AND type = 'table' AND rootpage > 0
                  """) == 3 else { throw CyanPackage.PackageError.corrupt }

        let header = try db.prepare("SELECT id, app_version, exported_at, host_name, volume_count FROM main.package")
        guard try header.next(), try header.integer(0) == 1 else { throw CyanPackage.PackageError.corrupt }
        let appVersion = try header.text(1)
        let exportedAt = Date(timeIntervalSinceReferenceDate: try header.real(2))
        let hostName = try header.text(3)
        let volumeCount = try header.integer(4)
        guard volumeCount >= 0, try !header.next() else { throw CyanPackage.PackageError.corrupt }

        let decoder = JSONDecoder()
        let directories = try db.prepare("SELECT position, metadata, node_count FROM main.volumes ORDER BY position")
        let nodes = try db.prepare("""
            SELECT id, volume_position, parent_id, uuid, name, kind, size, total, flags, mtime, file_ext
            FROM main.nodes ORDER BY id
            """)
        var volumes: [Volume] = []
        var nextID: Int64 = 1
        while try directories.next() {
            let position = try directories.integer(0)
            guard position == Int64(volumes.count), position < volumeCount else {
                throw CyanPackage.PackageError.corrupt
            }
            let data = try directories.blob(1)
            guard let metadata = try? decoder.decode(Volume.PackageMetadata.self, from: data) else {
                throw CyanPackage.PackageError.corrupt
            }
            let root = try readSnapshot(from: nodes, volume: position, count: directories.integer(2), nextID: &nextID)
            volumes.append(metadata.restoring(root: root))
        }
        guard Int64(volumes.count) == volumeCount, try !nodes.next() else {
            throw CyanPackage.PackageError.corrupt
        }
        return CyanPackage(formatVersion: Int(version), appVersion: appVersion, exportedAt: exportedAt,
                           hostName: hostName, volumes: volumes)
    }

    private static func readSnapshot(from rows: Statement, volume: Int64, count: Int64, nextID: inout Int64) throws -> Node {
        guard count > 0, count <= Int64.max - nextID else { throw CyanPackage.PackageError.corrupt }
        let offset = nextID - 1
        let lastID = nextID + count
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("CyanSnapshot-\(UUID().uuidString).sqlite")
        try SnapshotBuilder.write(to: url) { writer in
            while nextID < lastID {
                guard try rows.next(), try rows.integer(0) == nextID, try rows.integer(1) == volume else {
                    throw CyanPackage.PackageError.corrupt
                }
                var parentID: Int64?
                if !rows.isNull(2) {
                    let rawParent = try rows.integer(2)
                    guard rawParent > offset, rawParent < nextID else { throw CyanPackage.PackageError.corrupt }
                    parentID = rawParent - offset
                }
                try writer.append(readNode(from: rows), parentID: parentID)
                nextID += 1
            }
        }
        do {
            return try DiskSnapshot(url: url, temporary: true).root()
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    private static func readNode(from rows: Statement) throws -> Node {
        let flags = try rows.integer(8)
        let hasChildren = flags & 4 != 0
        guard (0...7).contains(flags), let kind = NodeKind(rawValue: try rows.text(5)),
              kind == .folder || !hasChildren else { throw CyanPackage.PackageError.corrupt }
        return Node(id: try rows.uuid(3), name: try rows.text(4), kind: kind,
                    size: try rows.integer(6), total: try rows.integer(7), partial: flags & 1 != 0,
                    mtime: try rows.real(9), ext: try rows.text(10), truncated: flags & 2 != 0,
                    children: hasChildren ? [] : nil)
    }

    private struct SQLiteFailure: LocalizedError {
        let detail: String
        var errorDescription: String? { "无法处理 SQLite 数据文件：\(detail)" }
    }

    final class Database {
        let handle: OpaquePointer

        init(_ url: URL, flags: Int32) throws {
            var handle: OpaquePointer?
            let code = url.withUnsafeFileSystemRepresentation { path in
                guard let path else { return SQLITE_CANTOPEN }
                return sqlite3_open_v2(path, &handle, flags, nil)
            }
            guard code == SQLITE_OK, let handle else {
                let detail = handle.map { String(cString: sqlite3_errmsg($0)) } ?? String(cString: sqlite3_errstr(code))
                if let handle { sqlite3_close(handle) }
                throw SQLiteFailure(detail: detail)
            }
            self.handle = handle
        }

        deinit { sqlite3_close_v2(handle) }

        func check(_ code: Int32) throws {
            guard code == SQLITE_OK else {
                throw SQLiteFailure(detail: String(cString: sqlite3_errmsg(handle)))
            }
        }

        func execute(_ sql: String) throws {
            try check(sqlite3_exec(handle, sql, nil, nil, nil))
        }

        func prepare(_ sql: String) throws -> Statement {
            try Statement(database: self, sql: sql)
        }

        func integer(_ sql: String) throws -> Int64 {
            let statement = try prepare(sql)
            guard try statement.next() else { throw CyanPackage.PackageError.corrupt }
            return try statement.integer(0)
        }
    }

    final class Statement {
        private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        private let database: Database
        private let handle: OpaquePointer

        init(database: Database, sql: String) throws {
            var statement: OpaquePointer?
            try database.check(sqlite3_prepare_v2(database.handle, sql, -1, &statement, nil))
            guard let statement else { throw CyanPackage.PackageError.corrupt }
            self.database = database
            handle = statement
        }

        deinit { sqlite3_finalize(handle) }

        func bind(_ value: Int64, at index: Int32) throws {
            try database.check(sqlite3_bind_int64(handle, index, value))
        }

        func bind(_ value: Double, at index: Int32) throws {
            guard value.isFinite else { throw CyanPackage.PackageError.corrupt }
            try database.check(sqlite3_bind_double(handle, index, value))
        }

        func bind(_ value: String, at index: Int32) throws {
            let count = UInt64(value.utf8.count)
            let code = value.withCString { sqlite3_bind_text64(handle, index, $0, count, Self.transient, UInt8(SQLITE_UTF8)) }
            try database.check(code)
        }

        func bind(_ value: Data, at index: Int32) throws {
            let code = value.withUnsafeBytes {
                sqlite3_bind_blob64(handle, index, $0.baseAddress, UInt64($0.count), Self.transient)
            }
            try database.check(code)
        }

        func bind(_ value: UUID, at index: Int32) throws {
            let code = withUnsafeBytes(of: value.uuid) {
                sqlite3_bind_blob64(handle, index, $0.baseAddress, UInt64($0.count), Self.transient)
            }
            try database.check(code)
        }

        func bindNull(at index: Int32) throws {
            try database.check(sqlite3_bind_null(handle, index))
        }

        fileprivate func bindValue(from row: Statement, column: Int32, at index: Int32) throws {
            try database.check(sqlite3_bind_value(handle, index, sqlite3_column_value(row.handle, column)))
        }

        func reset() throws {
            try database.check(sqlite3_reset(handle))
        }

        func run() throws {
            guard try !next() else { throw CyanPackage.PackageError.corrupt }
            try reset()
        }

        func next() throws -> Bool {
            switch sqlite3_step(handle) {
            case SQLITE_ROW: return true
            case SQLITE_DONE: return false
            case let code: try database.check(code)
            }
            throw CyanPackage.PackageError.corrupt
        }

        func isNull(_ index: Int32) -> Bool { sqlite3_column_type(handle, index) == SQLITE_NULL }

        func integer(_ index: Int32) throws -> Int64 {
            guard sqlite3_column_type(handle, index) == SQLITE_INTEGER else { throw CyanPackage.PackageError.corrupt }
            return sqlite3_column_int64(handle, index)
        }

        func real(_ index: Int32) throws -> Double {
            let type = sqlite3_column_type(handle, index)
            let value = sqlite3_column_double(handle, index)
            guard (type == SQLITE_FLOAT || type == SQLITE_INTEGER), value.isFinite else {
                throw CyanPackage.PackageError.corrupt
            }
            return value
        }

        func text(_ index: Int32) throws -> String {
            guard sqlite3_column_type(handle, index) == SQLITE_TEXT, let bytes = sqlite3_column_text(handle, index),
                  let text = String(bytes: UnsafeBufferPointer(start: bytes, count: Int(sqlite3_column_bytes(handle, index))),
                                    encoding: .utf8) else { throw CyanPackage.PackageError.corrupt }
            return text
        }

        func blob(_ index: Int32) throws -> Data {
            guard sqlite3_column_type(handle, index) == SQLITE_BLOB, let bytes = sqlite3_column_blob(handle, index) else {
                throw CyanPackage.PackageError.corrupt
            }
            return Data(bytes: bytes, count: Int(sqlite3_column_bytes(handle, index)))
        }

        func uuid(_ index: Int32) throws -> UUID {
            guard sqlite3_column_type(handle, index) == SQLITE_BLOB, let bytes = sqlite3_column_blob(handle, index),
                  sqlite3_column_bytes(handle, index) == 16 else { throw CyanPackage.PackageError.corrupt }
            return UUID(uuid: bytes.loadUnaligned(as: uuid_t.self))
        }
    }
}
