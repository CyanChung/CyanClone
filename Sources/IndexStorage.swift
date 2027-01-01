import Darwin
import Foundation
import SQLite3

/// 运行时索引的读写入口。图形界面与 CLI 使用相同的路径及恢复规则。
struct IndexStorage {
    static var isTrial: Bool {
        Bundle.main.object(forInfoDictionaryKey: "CyanCloneIsTrial") as? Bool == true
    }

    private static var applicationSupport: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
    }

    static var support: URL {
        applicationSupport.appendingPathComponent(isTrial ? "Cyan Clone Trial" : "Cyan Clone", isDirectory:true)
    }
    static var legacyURL: URL { support.appendingPathComponent("index.json") }
    static var defaultURL: URL {
        support.appendingPathComponent(isTrial ? "Cyan Clone Trial.cclibrary" : "Cyan Clone.cclibrary", isDirectory:true)
    }
    static var legacySources: [URL] {
        var sources = [legacyURL, support.appendingPathComponent("index.previous.json")]
        if !isTrial { sources.append(applicationSupport.appendingPathComponent("DriveShell/index.json")) }
        return sources
    }
    static var availableLegacy: [URL] { legacySources.filter { Revision(at:$0) != .missing } }
    static var hasLegacy: Bool { !availableLegacy.isEmpty }
    private static var preference: URL { support.appendingPathComponent("LibraryLocation.plist") }
    static var hasSelection: Bool { Revision(at:preference) != .missing }
    private struct Location: Codable {
        let path: String
        let bookmark: Data?
        let identity: UUID
        func resolve() -> URL {
            var stale = false
            if let bookmark, let moved = try? URL(resolvingBookmarkData:bookmark,
                    options:[.withoutUI,.withoutMounting], relativeTo:nil, bookmarkDataIsStale:&stale),
               IndexStorage(directory:moved).identity == identity { return moved }
            return URL(fileURLWithPath:path, isDirectory:true)
        }
    }
    private static func selection() throws -> Location {
        try PropertyListDecoder().decode(Location.self, from:Data(contentsOf:preference))
    }
    static var selectedURL: URL? { (try? selection())?.resolve() }
    static var indexURL: URL { (selectedURL ?? defaultURL).appendingPathComponent("index.sqlite") }

    private let directory: URL
    private var catalogURL: URL { directory.appendingPathComponent("index.sqlite") }
    private var identityURL: URL { directory.appendingPathComponent("LibraryID") }
    private var identity: UUID? {
        guard let text = try? String(contentsOf: identityURL, encoding:.utf8) else { return nil }
        return UUID(uuidString:text)
    }

    /// 创建和备份共用同卷临时目录。发布前目标路径不可见，也不允许替换已有文件。
    private static func createPackage(at target: URL, populate: (IndexStorage) throws -> Void) throws {
        let fm = FileManager.default
        guard target.isFileURL, target.pathExtension.lowercased() == "cclibrary" else { throw StoreFailure.invalid }
        guard Revision(at:target) == .missing else { throw CocoaError(.fileWriteFileExists) }
        let parent = target.deletingLastPathComponent()
        guard !parent.resolvingSymlinksInPath().pathComponents.contains(where: { $0.lowercased().hasSuffix(".cclibrary") })
            else { throw StorageError.nested }
        if parent.standardizedFileURL.path == support.standardizedFileURL.path {
            try fm.createDirectory(at:parent, withIntermediateDirectories:true)
        }
        let stage = parent.appendingPathComponent(".cyan-create-\(UUID().uuidString).cclibrary", isDirectory:true)
        try fm.createDirectory(at:stage, withIntermediateDirectories:false, attributes:[.posixPermissions:0o700])
        defer { try? fm.removeItem(at:stage) }
        try populate(IndexStorage(directory:stage))
        try Task.checkCancellation()
        guard renamex_np(stage.path,target.path,UInt32(RENAME_EXCL)) == 0
            else { throw NSError(domain:NSPOSIXErrorDomain,code:Int(errno)) }
    }

    static func activate(_ url: URL, create: Bool, migrate: Bool = false, legacySource: URL? = nil) throws -> LoadedIndex {
        let target = url.standardizedFileURL
        let fm = FileManager.default
        guard target.pathExtension.lowercased() == "cclibrary" else { throw StoreFailure.invalid }
        let store = IndexStorage(directory:target)
        if create {
            try createPackage(at:target) { draft in
                guard migrate else {
                    _ = try draft.publish([], from:draft.empty(), source:nil)
                    return
                }
                guard let legacy = legacySource ?? availableLegacy.first, legacySources.contains(legacy)
                    else { throw StorageError.legacyInvalid }
                let before = Revision(at:legacy)
                guard let original = draft.readLegacy(legacy, revision:before) else { throw StorageError.legacyInvalid }
                let base = LoadedIndex(volumes:original.volumes, scanHistory:original.scanHistory,
                    warning:nil, hasBackup:false, revision:.missing, directory:draft.directory)
                let migrated = try draft.publish(original.volumes, from:base, source:(legacy,before))
                guard migrated.volumes.map(\.id) == original.volumes.map(\.id),
                      migrated.scanHistory.map(\.id) == original.scanHistory.map(\.id) else { throw StoreFailure.invalid }
            }
        }
        guard let id = store.identity else { throw StoreFailure.invalid }
        let loaded = try store.read()
        guard loaded.libraryID == id else { throw StorageError.offline }
        let bookmark = try? target.bookmarkData(options:.minimalBookmark, includingResourceValuesForKeys:nil, relativeTo:nil)
        let selection = Location(path:target.path, bookmark:bookmark, identity:id)
        try fm.createDirectory(at:support, withIntermediateDirectories:true)
        try PropertyListEncoder().encode(selection).write(to:preference, options:.atomic)
        return loaded
    }

    /// 精确复制本次发布的目录、历史和对应快照。副本拥有独立身份，不改变当前工作库的选择。
    static func backup(_ loaded: LoadedIndex, to destination: URL,
                       progress: @Sendable (Int, Int) -> Void = { _, _ in }) throws {
        try Task.checkCancellation()
        guard !loaded.needsRecovery else { throw StorageError.recoveryRequired }
        let source = IndexStorage(directory:loaded.directory)
        func checkSource() throws {
            guard let id = loaded.libraryID, source.identity == id, Revision(at:source.directory).isDirectory,
                  Revision(at:source.snapshots).isDirectory else { throw StorageError.offline }
            guard loaded.revision.isRegularFile, Revision(at:source.catalogURL) == loaded.revision
                else { throw StorageError.primaryChanged }
            if hasSelection {
                let active = try selection()
                guard active.identity == id,
                      active.resolve().resolvingSymlinksInPath().path == loaded.directory.resolvingSymlinksInPath().path
                    else { throw StorageError.primaryChanged }
            }
        }
        try checkSource()
        let lock = try source.lockDirectory(shared:true)
        defer { close(lock) }
        try checkSource()
        try createPackage(at:destination.standardizedFileURL) { draft in
            try FileManager.default.createDirectory(at:draft.snapshots, withIntermediateDirectories:false,
                                                     attributes:[.posixPermissions:0o700])
            try Data(UUID().uuidString.utf8).write(to:draft.identityURL, options:.withoutOverwriting)
            close(try draft.lockDirectory())
            try copyDatabase(source.catalogURL, to:draft.catalogURL)
            let records = try draft.entries(draft.catalogURL)
            var copied = Set<UUID>()
            for (index, record) in records.enumerated() {
                if copied.insert(record.key).inserted {
                    try copyDatabase(source.location(record.key), to:draft.location(record.key))
                }
                progress(index + 1, records.count)
                try Task.checkCancellation()
            }
            let copy = try draft.readCatalog(draft.catalogURL)
            guard copy.volumes.map(\.id) == loaded.volumes.map(\.id), copy.scanHistory == loaded.scanHistory
                else { throw StoreFailure.invalid }
            try checkSource()
        }
    }

    /// 同卷优先使用写时复制，不建立硬链接。跨卷按块复制，大文件也能及时取消。
    private static func copyDatabase(_ source: URL, to target: URL) throws {
        try Task.checkCancellation()
        let before = Revision(at:source)
        guard before.isRegularFile else { throw StoreFailure.invalid }
        if clonefile(source.path, target.path, UInt32(CLONE_NOFOLLOW | CLONE_NOOWNERCOPY)) != 0 {
            let input = open(source.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
            guard input >= 0 else { throw NSError(domain:NSPOSIXErrorDomain, code:Int(errno)) }
            let reader = FileHandle(fileDescriptor:input, closeOnDealloc:true)
            let output = open(target.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard output >= 0 else { throw NSError(domain:NSPOSIXErrorDomain, code:Int(errno)) }
            let writer = FileHandle(fileDescriptor:output, closeOnDealloc:true)
            while let chunk = try reader.read(upToCount:1 << 20), !chunk.isEmpty {
                try Task.checkCancellation()
                try writer.write(contentsOf:chunk)
            }
            try writer.synchronize()
            try writer.close()
        }
        guard Revision(at:source) == before, Revision(at:target).isRegularFile else { throw StoreFailure.invalid }
        let db = try StoreDB(target)
        sqlite3_progress_handler(db.db, 4096, { _ in Task.isCancelled ? 1 : 0 }, nil)
        do {
            let check = try db.query("PRAGMA quick_check(1)")
            guard try check.next(), try check.text(0) == "ok" else { throw StoreFailure.invalid }
        } catch {
            try Task.checkCancellation()
            throw error
        }
    }

    static func reopen() throws -> LoadedIndex {
        let saved = try selection()
        let store = IndexStorage(directory:saved.resolve())
        guard store.identity == saved.identity else { throw StorageError.offline }
        let loaded = try store.read()
        guard loaded.libraryID == saved.identity else { throw StorageError.offline }
        return loaded
    }

    static func load(readOnly: Bool = false) -> LoadedIndex {
        let store = IndexStorage(directory:defaultURL)
        if hasSelection {
            do { return try reopen() }
            catch { return store.empty(warning:error.localizedDescription, revision:.inaccessible) }
        }
        if store.identity != nil {
            do { return try store.read() }
            catch { return store.empty(warning:error.localizedDescription,revision:.inaccessible) }
        }
        if Revision(at:defaultURL) != .missing { return store.empty(warning:StoreFailure.invalid.localizedDescription,revision:.inaccessible) }
        if let source = availableLegacy.first {
            if readOnly {
                guard let file = store.readLegacy(source, revision:Revision(at:source)) else {
                    return store.empty(warning:StorageError.legacyInvalid.localizedDescription,revision:.inaccessible)
                }
                for volume in file.volumes { volume.root.linkParents() }
                return LoadedIndex(volumes:file.volumes, scanHistory:file.scanHistory, warning:nil,
                                   hasBackup:false, revision:.inaccessible, directory:defaultURL)
            }
            do { return try activate(defaultURL,create:true,migrate:true) }
            catch { return store.empty(warning:error.localizedDescription,revision:.inaccessible) }
        }
        return store.empty()
    }

    private func empty(warning:String? = nil, revision:Revision = .missing) -> LoadedIndex {
        LoadedIndex(volumes:[], scanHistory:[], warning:warning, hasBackup:false, revision:revision, directory:directory)
    }

    private var backupURL: URL { directory.appendingPathComponent("index.previous.sqlite") }
    private var snapshots: URL { directory.appendingPathComponent("Snapshots", isDirectory: true) }

    /// 文件名仅来自本机生成的 UUID。目录库不保存外来路径或可执行 SQL。
    private struct Entry: Codable {
        let key: UUID
        let root: UUID
        let size: Int
        let metadata: Volume.PackageMetadata
        let history: [ScanHistoryEntry]
    }

    private func location(_ key: UUID) -> URL {
        snapshots.appendingPathComponent(key.uuidString + ".sqlite")
    }

    struct LoadedIndex {
        let volumes: [Volume]
        let scanHistory: [ScanHistoryEntry]
        let warning: String?
        var needsRecovery: Bool { warning != nil }
        let hasBackup: Bool
        fileprivate let revision: Revision
        let directory: URL
        fileprivate(set) var libraryID: UUID? = nil
    }

    fileprivate enum Revision: Equatable {
        case missing
        case inaccessible
        case present(type: String, fileNumber: UInt64?, deviceNumber: UInt64?, size: UInt64?, modified: Date?)

        init(at url: URL) {
            do {
                let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
                self = .present(type: (attributes[.type] as? FileAttributeType)?.rawValue ?? "",
                                fileNumber: (attributes[.systemFileNumber] as? NSNumber)?.uint64Value,
                                deviceNumber: (attributes[.systemNumber] as? NSNumber)?.uint64Value,
                                size: (attributes[.size] as? NSNumber)?.uint64Value,
                                modified: attributes[.modificationDate] as? Date)
            } catch {
                let error = error as NSError
                if (error.domain == NSCocoaErrorDomain
                    && [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(error.code))
                    || (error.domain == NSPOSIXErrorDomain && error.code == Int(ENOENT)) {
                    self = .missing
                } else {
                    self = .inaccessible
                }
            }
        }

        var isRegularFile: Bool {
            if case .present(let type, _, _, _, _) = self { return type == FileAttributeType.typeRegular.rawValue }
            return false
        }

        var isDirectory: Bool {
            if case .present(let type, _, _, _, _) = self { return type == FileAttributeType.typeDirectory.rawValue }
            return false
        }
    }

    enum StorageError: LocalizedError {
        case primaryChanged, recoveryRequired, inaccessible, busy, offline, legacyInvalid, nested

        var errorDescription: String? {
            switch self {
            case .offline: return "找不到上次的工作库。请接回原来的硬盘，或选择已有的 .cclibrary。"
            case .nested: return "请选择其他位置，工作库不能放在另一个工作库里面。"
            case .legacyInvalid: return "无法完整读取旧索引，原文件已保留。请核对旧索引或从备份恢复。"
            case .primaryChanged: return "索引在打开后被其他进程更改。请重新打开应用后再试。"
            case .recoveryRequired: return "现有索引需要恢复。请通过文件菜单恢复备份或导入 .cyan 数据包。"
            case .inaccessible: return "无法确认现有索引状态。请确认应用有权读取索引目录。"
            case .busy: return "另一个进程正在保存索引，请稍后重试。"
            }
        }
    }

    private func read() throws -> LoadedIndex {
        guard let id = identity else { throw StorageError.offline }
        guard Revision(at:directory).isDirectory, Revision(at:snapshots).isDirectory else { throw StoreFailure.invalid }
        let revision = Revision(at: catalogURL)
        let backup = Revision(at: backupURL)
        func readSupported(_ url: URL) throws -> LibraryFile? {
            do { return try readCatalog(url) }
            catch StoreFailure.newerVersion { throw StoreFailure.newerVersion }
            catch { return nil }
        }
        if revision.isRegularFile, let result = try readSupported(catalogURL), Revision(at: catalogURL) == revision {
            return LoadedIndex(volumes: result.volumes, scanHistory: result.scanHistory,
                               warning: nil, hasBackup: false, revision: revision, directory:directory, libraryID:id)
        }
        if backup.isRegularFile, let result = try readSupported(backupURL), Revision(at: backupURL) == backup {
            return LoadedIndex(volumes: result.volumes, scanHistory: result.scanHistory,
                               warning: "本机目录库无法读取，已打开上一次备份。请在文件菜单确认恢复，原文件会保留。",
                               hasBackup: true, revision: revision, directory:directory, libraryID:id)
        }
        throw StoreFailure.invalid
    }

    private func readLegacy(_ url: URL, revision: Revision) -> LibraryFile? {
        guard revision.isRegularFile,
              let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              var file = try? JSONDecoder().decode(LibraryFile.self, from: data),
              Revision(at: url) == revision else { return nil }
        let retained = ScanHistoryEntry.reconciled(file.scanHistory, with: file.volumes)
        guard Set(file.scanHistory.map(\.id)).isSubset(of: Set(retained.map(\.id))) else { return nil }
        file.scanHistory = retained
        return file
    }

    private func entries(_ url: URL) throws -> [Entry] {
        let db = try StoreDB(url)
        guard try db.number("PRAGMA application_id") == 1129922883 else { throw StoreFailure.invalid }
        let version = try db.number("PRAGMA user_version")
        guard version <= 1 else { throw StoreFailure.newerVersion }
        guard version == 1 else { throw StoreFailure.invalid }
        let expected = try db.number("SELECT volume_count FROM catalog WHERE id=1")
        let rows = try db.query("SELECT position, payload FROM volumes ORDER BY position")
        let decoder = JSONDecoder()
        var result: [Entry] = []
        while try rows.next() {
            guard try rows.integer(0) == Int64(result.count) else { throw StoreFailure.invalid }
            result.append(try decoder.decode(Entry.self, from: rows.data(1)))
        }
        guard Int64(result.count) == expected else { throw StoreFailure.invalid }
        return result
    }

    private func readCatalog(_ url: URL, reuse: [URL:Node] = [:]) throws -> LibraryFile {
        var result = LibraryFile()
        for entry in try entries(url) {
            let file = location(entry.key)
            guard try file.resourceValues(forKeys: [.fileSizeKey]).fileSize == entry.size else { throw StoreFailure.invalid }
            let root = try reuse[file] ?? DiskSnapshot(url:file).root()
            let volume = entry.metadata.restoring(root:root)
            guard root.id == entry.root, entry.history.allSatisfy({ $0.volumeID == volume.id })
                else { throw StoreFailure.invalid }
            result.volumes.append(volume)
            result.scanHistory.append(contentsOf:entry.history)
        }
        try result.validate()
        return result
    }

    private func writeCatalog(_ records: [Entry], to url: URL) throws {
        let db = try StoreDB(url, create:true)
        // 每次仅写入盘档案和短历史。关闭事务与日志后原子切换单文件，保留前一版。
        try db.execute("""
            PRAGMA journal_mode=DELETE;
            PRAGMA synchronous=FULL;
            BEGIN IMMEDIATE;
            PRAGMA application_id=1129922883;
            PRAGMA user_version=1;
            CREATE TABLE catalog (id INTEGER PRIMARY KEY, volume_count INTEGER NOT NULL) STRICT;
            INSERT INTO catalog VALUES (1,\(records.count));
            CREATE TABLE volumes (position INTEGER PRIMARY KEY, payload BLOB NOT NULL) STRICT;
            """)
        let encoder = JSONEncoder()
        for (i, record) in records.enumerated() {
            let insert = try db.query("INSERT INTO volumes VALUES (?,?)", [Int64(i)])
            try insert.put(encoder.encode(record), 2)
            guard try !insert.next() else { throw StoreFailure.invalid }
        }
        try db.execute("COMMIT")
    }

    static func write(_ volumes: [Volume], from loaded: LoadedIndex,
                      allowRecovery: Bool = false) throws -> LoadedIndex {
        guard !loaded.needsRecovery || (allowRecovery && loaded.hasBackup) else { throw StorageError.recoveryRequired }
        return try IndexStorage(directory:loaded.directory).publish(volumes, from:loaded, source:nil)
    }

    private func publish(_ volumes: [Volume], from loaded: LoadedIndex,
                                source: (URL,Revision)?) throws -> LoadedIndex {
        guard loaded.revision == .missing || loaded.revision.isRegularFile else { throw StorageError.inaccessible }
        let history = ScanHistoryEntry.reconciled(loaded.scanHistory, with: volumes, replacing: loaded.volumes)
        try LibraryFile(volumes:volumes, scanHistory:history).validate()
        let grouped = Dictionary(grouping: history, by: \.volumeID)
        let fm = FileManager.default
        guard Revision(at:catalogURL) == loaded.revision else { throw StorageError.primaryChanged }
        if loaded.revision == .missing && !loaded.hasBackup {
            try fm.createDirectory(at:snapshots, withIntermediateDirectories:true, attributes:[.posixPermissions:0o700])
        } else {
            guard let id = loaded.libraryID, identity == id, fm.fileExists(atPath:snapshots.path) else { throw StorageError.offline }
        }
        guard Revision(at:directory).isDirectory, Revision(at:snapshots).isDirectory else { throw StoreFailure.invalid }
        let lock = try lockDirectory()
        defer { close(lock) }
        guard Revision(at:catalogURL) == loaded.revision else { throw StorageError.primaryChanged }
        if loaded.revision == .missing, identity == nil {
            try Data(UUID().uuidString.utf8).write(to:identityURL, options:.withoutOverwriting)
        }
        guard let id = identity, loaded.libraryID == nil || id == loaded.libraryID else { throw StorageError.offline }

        var created: [URL] = []
        let temporary = directory.appendingPathComponent(".catalog-\(UUID().uuidString)")
        var published = false
        defer {
            if !published {
                try? fm.removeItem(at:temporary)
                for path in created { try? fm.removeItem(at:path) }
            }
        }
        var records: [Entry] = []
        var reuse: [URL:Node] = [:]
        for volume in volumes {
            let root = volume.root
            let key: UUID
            let target: URL
            if let disk = root.snapshot, !disk.temporary, root.rowID == 1,
               let id = UUID(uuidString:disk.url.deletingPathExtension().lastPathComponent), disk.url.path == location(id).path {
                key = id
                target = disk.url
                reuse[target] = root
            } else {
                key = UUID()
                target = location(key)
                created.append(target)
                if let disk = root.snapshot, root.rowID == 1 {
                    try fm.copyItem(at:disk.url, to:target)
                } else {
                    try SnapshotBuilder.write(root, to:target)
                }
            }
            guard let size = try target.resourceValues(forKeys:[.fileSizeKey]).fileSize, size > 0
                else { throw StoreFailure.invalid }
            records.append(Entry(key:key, root:root.id, size:size, metadata:Volume.PackageMetadata(volume),
                                 history:grouped[volume.id] ?? []))
        }
        try writeCatalog(records, to:temporary)
        let result = try readCatalog(temporary, reuse:reuse)
        guard result.volumes.map(\.id) == volumes.map(\.id), result.scanHistory.count == history.count
            else { throw StoreFailure.invalid }
        if let (url,revision) = source, Revision(at:url) != revision { throw StorageError.primaryChanged }
        guard identity == id else { throw StorageError.offline }
        guard Revision(at:catalogURL) == loaded.revision else { throw StorageError.primaryChanged }
        // 只有被替换的旧备份明确引用过的文件才可能被回收，不能按文件名批量删除。
        var displaced = Set<UUID>()
        if loaded.revision != .missing {
            if !loaded.needsRecovery && Revision(at:backupURL).isRegularFile {
                do { displaced = Set(try entries(backupURL).map(\.key)) }
                catch StoreFailure.newerVersion { throw StoreFailure.newerVersion }
                catch {
                    try preserve(backupURL, to:directory.appendingPathComponent("index.unreadable-\(UUID().uuidString).sqlite"))
                }
            }
            let destination = loaded.needsRecovery
                ? directory.appendingPathComponent("index.unreadable-\(UUID().uuidString).sqlite") : backupURL
            try preserve(catalogURL, to:destination)
            guard Revision(at:catalogURL) == loaded.revision else { throw StorageError.primaryChanged }
        }
        guard rename(temporary.path, catalogURL.path) == 0
            else { throw NSError(domain:NSPOSIXErrorDomain, code:Int(errno)) }
        published = true
        if !loaded.needsRecovery { collectSuperseded(displaced, keeping: Set(records.map(\.key))) }
        return LoadedIndex(volumes: result.volumes, scanHistory:result.scanHistory,
                           warning:nil, hasBackup:false, revision:Revision(at:catalogURL), directory:directory, libraryID:id)
    }

    /// 清理既不属于当前或上次发布，也没有窗口或其他进程在读取的旧快照。
    private func collectSuperseded(_ displaced: Set<UUID>, keeping keys: Set<UUID>) {
        let fm = FileManager.default
        let pending = directory.appendingPathComponent("PendingCleanup.plist")
        var candidates = displaced
        if Revision(at:pending).isRegularFile, let bytes = try? Data(contentsOf:pending),
           let waiting = try? PropertyListDecoder().decode(Set<UUID>.self, from:bytes) {
            candidates.formUnion(waiting)
        }
        guard !candidates.isEmpty, Revision(at:snapshots).isDirectory,
              let catalogs = try? fm.contentsOfDirectory(at:directory, includingPropertiesForKeys:nil) else { return }
        var keep = keys
        for catalog in catalogs where catalog.path == backupURL.path || catalog.lastPathComponent.hasPrefix("index.unreadable-") {
            guard catalog.pathExtension == "sqlite" else { continue }
            guard let prior = try? entries(catalog) else { return }
            keep.formUnion(prior.map(\.key))
        }
        var deferred = Set<UUID>()
        for key in candidates.subtracting(keep) {
            let url = location(key)
            let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0 else { continue }
            defer { close(fd) }
            guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { deferred.insert(key); continue }
            guard (try? StoreDB(url).number("PRAGMA application_id")) == 1129922899 else { continue }
            try? fm.removeItem(at:url)
        }
        if deferred.isEmpty {
            if Revision(at:pending).isRegularFile { try? fm.removeItem(at:pending) }
        } else {
            try? PropertyListEncoder().encode(deferred).write(to:pending, options:.atomic)
        }
    }

    private func lockDirectory(shared: Bool = false) throws -> Int32 {
        let path = directory.appendingPathComponent("index.lock")
        let fd = try path.withUnsafeFileSystemRepresentation { fsPath in
            guard let fsPath else { throw CocoaError(.fileWriteInvalidFileName) }
            let mode = shared ? O_RDONLY : (O_CREAT | O_RDWR)
            return open(fsPath, mode | O_NOFOLLOW | O_CLOEXEC, 0o600)
        }
        guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        guard flock(fd, (shared ? LOCK_SH : LOCK_EX) | LOCK_NB) == 0 else {
            let error = errno
            close(fd)
            if error == EWOULDBLOCK { throw StorageError.busy }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(error))
        }
        return fd
    }

    private func preserve(_ source: URL, to destination: URL) throws {
        let fm = FileManager.default
        let scratch = directory.appendingPathComponent(".index-copy-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: scratch) }
        do {
            try fm.linkItem(at: source, to: scratch)
        } catch {
            try fm.copyItem(at: source, to: scratch)
        }
        let result = try scratch.withUnsafeFileSystemRepresentation { sourcePath in
            try destination.withUnsafeFileSystemRepresentation { destinationPath in
                guard let sourcePath, let destinationPath else { throw CocoaError(.fileWriteInvalidFileName) }
                return rename(sourcePath, destinationPath)
            }
        }
        guard result == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
    }
}
