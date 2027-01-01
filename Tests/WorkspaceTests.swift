import Foundation

@main
struct WorkspaceTests {
    // macOS 可能将 /var 下的工作库书签解析到 /private/var。
    private static func sameDirectory(_ lhs: URL?, _ rhs: URL) -> Bool {
        lhs?.resolvingSymlinksInPath().path == rhs.resolvingSymlinksInPath().path
    }

    private final class CopyProgress: @unchecked Sendable {
        private let lock = NSLock()
        private var completed = 0
        var count: Int { lock.withLock { completed } }

        func record(_ value: Int, _ total: Int) {
            lock.withLock {
                precondition(total == 2 && value == completed + 1)
                completed = value
            }
        }
    }

    private static func checkBackup(_ saved: IndexStorage.LoadedIndex, in home: URL) async throws -> URL {
        let fm = FileManager.default
        let source = saved.directory
        let destination = home.appendingPathComponent("资料备份 #1.cclibrary", isDirectory:true)
        let preference = IndexStorage.support.appendingPathComponent("LibraryLocation.plist")
        let before = try Data(contentsOf:preference)
        let tracker = CopyProgress()
        try IndexStorage.backup(saved, to:destination) { done, total in
            tracker.record(done, total)
            precondition(!FileManager.default.fileExists(atPath:destination.path))
        }
        let after = try Data(contentsOf:preference)
        let current = try IndexStorage.reopen()
        precondition(before == after && sameDirectory(current.directory, source) && tracker.count == 2)
        let sourceID = try Data(contentsOf:source.appendingPathComponent("LibraryID"))
        let copyID = try Data(contentsOf:destination.appendingPathComponent("LibraryID"))
        precondition(sourceID != copyID)
        let copiedCatalog = destination.appendingPathComponent("index.sqlite")
        let firstCatalog = try Data(contentsOf:copiedCatalog)
        do {
            try IndexStorage.backup(saved, to:destination)
            fatalError("不应覆盖已有的备份")
        } catch CocoaError.fileWriteFileExists {}
        let unchanged = try Data(contentsOf:copiedCatalog)
        precondition(unchanged == firstCatalog)
        do {
            try IndexStorage.backup(saved, to:source.appendingPathComponent("不应嵌套.cclibrary"))
            fatalError("工作库内不应嵌入备份")
        } catch IndexStorage.StorageError.nested {}
        let cancelled = home.appendingPathComponent("取消.cclibrary")
        let interrupted = CopyProgress()
        let task = Task.detached {
            try IndexStorage.backup(saved, to:cancelled) { done, total in
                interrupted.record(done, total)
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        do {
            try await task.value
            fatalError("取消后不应发布备份")
        } catch is CancellationError {}
        let contents = try fm.contentsOfDirectory(atPath:home.path)
        precondition(interrupted.count == 1 && !fm.fileExists(atPath:cancelled.path))
        precondition(!contents.contains(where:{ $0.hasPrefix(".cyan-create-") }))
        let afterCancel = try Data(contentsOf:preference)
        precondition(afterCancel == before)
        print("PASS independent backup identity, progress, unchanged selection, no overwrite, nesting or cancellation leftovers")

        _ = try IndexStorage.activate(destination, create:false)
        let copy = try IndexStorage.reopen()
        precondition(sameDirectory(copy.directory, destination) && !copy.needsRecovery)
        precondition(copy.scanHistory == saved.scanHistory && copy.volumes.map(\.id) == saved.volumes.map(\.id))
        for (original, archived) in zip(saved.volumes, copy.volumes) {
            let originalURL = original.root.snapshot!.url
            let copyURL = archived.root.snapshot!.url
            precondition(sameDirectory(copyURL.deletingLastPathComponent().deletingLastPathComponent(), destination))
            let originalAttrs = try fm.attributesOfItem(atPath:originalURL.path)
            let copyAttrs = try fm.attributesOfItem(atPath:copyURL.path)
            precondition(originalAttrs[.systemFileNumber] as? NSNumber != copyAttrs[.systemFileNumber] as? NSNumber)
            precondition(fm.contentsEqual(atPath:originalURL.path, andPath:copyURL.path))
        }
        let item = copy.volumes[0].root.children!.first!.children!.first!
        precondition(item.name == "采访 01.mov" && item.total == 120 && copy.volumes[1].root.kind == .symlink)
        var updated = copy.volumes
        updated[0].customName = "仅修改副本"
        _ = try IndexStorage.write(updated, from:copy)
        let changedCopy = try IndexStorage.reopen()
        precondition(changedCopy.volumes[0].customName == "仅修改副本")
        let sourceAgain = try IndexStorage.activate(source,create:false)
        precondition(sourceAgain.volumes[0].customName == "项目归档" && sourceAgain.scanHistory == saved.scanHistory)
        print("PASS backup reopens with matching snapshots and history, edits on backup leave source unchanged")
        return destination
    }

    @MainActor static func waitForOpen(_ store: LibraryStore) async throws {
        for _ in 0..<1000 {
            if !store.openingIndex { return }
            try await Task.sleep(nanoseconds:10_000_000)
        }
        fatalError("工作库未能在时限内打开")
    }

    @MainActor private static func checkLocations(_ store: LibraryStore, source: URL, copy: URL) async throws {
        let volume = store.volumes[0]
        precondition(store.path.map(\.name) == ["素材"])
        precondition(store.lastLocationNames(for:volume) == ["素材"])
        var changed = volume
        changed.path = "/offline/other"
        precondition(store.lastLocationNames(for:changed).isEmpty)
        changed = volume
        changed.scope = .device
        precondition(store.lastLocationNames(for:changed).isEmpty)
        changed = volume
        changed.sourceIdentity = IndexedSourceIdentity(volumeUUID:"disk-A", rootFileID:42)
        precondition(store.lastLocationNames(for:changed).isEmpty)
        changed.sourceIdentity = IndexedSourceIdentity(volumeUUID:"disk-B", rootFileID:41)
        precondition(store.lastLocationNames(for:changed).isEmpty)
        changed.sourceIdentity = nil
        precondition(store.lastLocationNames(for:changed).isEmpty)
        changed = volume
        changed.root = Node(name:"空快照", kind:.folder, children:[])
        precondition(store.lastLocationNames(for:changed) == ["素材"]) // 列表只读偏好

        store.openWorkspace(copy)
        try await waitForOpen(store)
        precondition(sameDirectory(store.workspaceURL, copy) && store.volumes[0].id == volume.id)
        precondition(store.path.isEmpty && store.lastLocationNames(for:store.volumes[0]).isEmpty)
        let folder = store.volumes[0].root.children!.first!
        store.columnChain = [folder]
        precondition(store.lastLocationNames(for:store.volumes[0]).isEmpty)
        store.enter(folder)
        precondition(store.lastLocationNames(for:store.volumes[0]) == ["素材"])

        // 模拟同一卷重扫后旧行号被其他目录占用，必须按名称找回。
        let previous = try IndexStorage.reopen()
        var rescanned = previous.volumes
        rescanned[0].root = Node(name:"磁盘", kind:.folder, children:[
            Node(name:"A", kind:.folder, children:[]), Node(name:"素材", kind:.folder, children:[])
        ])
        rescanned[0].fileCount = 0
        rescanned[0].folderCount = 2
        rescanned[0].totalBytes = 0
        rescanned[0].scannedAt.addTimeInterval(10)
        _ = try IndexStorage.write(rescanned, from:previous)
        store.openWorkspace(copy)
        try await waitForOpen(store)
        precondition(store.path.map(\.name) == ["素材"] && store.path.last?.rowID != folder.rowID)
        store.goUp()
        store.openWorkspace(source)
        try await waitForOpen(store)
        precondition(store.path.map(\.name) == ["素材"])
        store.goUp()
        store.openWorkspace(source)
        try await waitForOpen(store)
        precondition(store.path.isEmpty && store.lastLocationNames(for:store.volumes[0]).isEmpty)
        let legacy = UserDefaults.standard.dictionary(forKey:"LastPaths")
        precondition(legacy?[volume.id.uuidString] as? [String] == ["素材"])
        print("PASS legacy location retained, backups isolated, source and scope checked, stale snapshot row re-resolved")
    }

    @MainActor static func main() async throws {
        let fm = FileManager.default
        guard let path = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],
              IndexStorage.support.path.hasPrefix(path + "/"),
              !fm.fileExists(atPath:IndexStorage.support.path) else { fatalError("需要独立的空白测试目录") }
        let home = URL(fileURLWithPath:path, isDirectory:true)
        let selected = home.appendingPathComponent("资料 100% #1.cclibrary",isDirectory:true)
        let other = home.appendingPathComponent("第二个.cclibrary",isDirectory:true)
        try fm.createDirectory(at:IndexStorage.support, withIntermediateDirectories:true)
        let legacy = IndexStorage.legacyURL
        let backup = IndexStorage.support.appendingPathComponent("index.previous.json")
        let clip = Node(name:"采访 01.mov", kind:.file, size:120, total:120, mtime:105, ext:"mov")
        let folder = Node(name:"素材", kind:.folder, total:120, children:[clip])
        let volume = Volume(name:"磁盘", path:"/offline/project", scannedAt:Date(timeIntervalSince1970:110),
                            maxDepth:5, fileCount:1, folderCount:1, totalBytes:120,
                            scope:.folder, sourceIdentity:IndexedSourceIdentity(volumeUUID:"disk-A", rootFileID:41),
                            customName:"项目归档", root:Node(name:"磁盘", kind:.folder, total:120, children:[folder]))
        let link = Volume(name:"链接", path:"/offline/link", scannedAt:Date(timeIntervalSince1970:120),
                          maxDepth:2, fileCount:0, folderCount:0, totalBytes:0, scope:.folder,
                          root:Node(name:"链接", kind:.symlink))
        var old = volume
        old.scannedAt.addTimeInterval(-5)
        let history = [ScanHistoryEntry(old), ScanHistoryEntry(volume), ScanHistoryEntry(link)]
        let bytes = try JSONEncoder().encode(LibraryFile(volumes:[volume, link], scanHistory:history))
        try bytes.write(to:legacy)
        try bytes.write(to:backup)
        let gui = LibraryStore(backgroundLoad:true)
        let preview = IndexStorage.load(readOnly:true)
        precondition(preview.volumes.count == 2 && !gui.openingIndex && gui.choosingWorkspace)
        precondition(!IndexStorage.hasSelection && !fm.fileExists(atPath:IndexStorage.defaultURL.path))
        print("PASS GUI first launch and CLI preview leave old library in place")

        let bad = Data("broken".utf8)
        try bad.write(to:legacy, options:.atomic)
        gui.openWorkspace(selected, create:true, migrate:true)
        try await waitForOpen(gui)
        precondition(gui.workspaceIssue != nil && gui.choosingWorkspace && !IndexStorage.hasSelection)
        precondition(!fm.fileExists(atPath:selected.path))
        let leftovers = try fm.contentsOfDirectory(atPath:path)
        precondition(!leftovers.contains(where:{ $0.hasPrefix(".cyan-create-") }))
        UserDefaults.standard.set([volume.id.uuidString:["素材"]], forKey:"LastPaths")
        gui.openWorkspace(selected, create:true, migrate:true, legacySource:backup)
        try await waitForOpen(gui)
        precondition(!gui.choosingWorkspace && gui.workspaceIssue == nil && sameDirectory(gui.workspaceURL, selected))
        let primaryBytes = try Data(contentsOf:legacy)
        let backupBytes = try Data(contentsOf:backup)
        precondition(primaryBytes == bad && backupBytes == bytes)
        let saved = try IndexStorage.reopen()
        precondition(saved.volumes.map(\.id) == [volume.id,link.id] && saved.scanHistory == history)
        precondition(saved.volumes[0].customName == "项目归档" && saved.volumes[1].root.kind == .symlink)
        let item = saved.volumes[0].root.children!.first!.children!.first!
        precondition(item.id == clip.id && item.parent?.id == folder.id && item.mtime == clip.mtime)
        print("PASS failed migration leaves no partial library, explicit backup restores names, link, ancestors and history")
        let copy = try await checkBackup(saved, in:home)
        try await checkLocations(gui, source:selected, copy:copy)

        let catalog = IndexStorage.indexURL
        let original = try Data(contentsOf:catalog)
        do {
            _ = try IndexStorage.activate(selected,create:true)
            fatalError("不应覆盖同名工作库")
        } catch CocoaError.fileWriteFileExists {}
        do {
            _ = try IndexStorage.activate(selected.appendingPathComponent("嵌套.cclibrary"), create:true)
            fatalError("工作库不应嵌套")
        } catch IndexStorage.StorageError.nested {}
        let unchanged = try Data(contentsOf:catalog)
        precondition(unchanged == original)
        let next = LibraryStore(backgroundLoad:true)
        try await waitForOpen(next)
        precondition(!next.choosingWorkspace && next.volumes.count == 2)
        let first = next.volumes[0].root.children!.first!
        next.enter(first)
        next.selectOnly(first.children!.first!)
        next.columnChain = [first]
        next.searchText = "采访"
        next.openWorkspace(other, create:true)
        try await waitForOpen(next)
        precondition(next.volumes.isEmpty && next.path.isEmpty && next.columnChain.isEmpty &&
                     next.selectedVolumeID == nil && next.selectedNodes.isEmpty && next.searchText.isEmpty)
        next.openWorkspace(selected)
        try await waitForOpen(next)
        precondition(next.volumes.count == 2 && sameDirectory(next.workspaceURL, selected))
        print("PASS no overwrite, no nesting, reopen, workspace switch resets active selection")

        let idFile = selected.appendingPathComponent("LibraryID")
        let id = try Data(contentsOf:idFile)
        try Data(UUID().uuidString.utf8).write(to:idFile,options:.atomic)
        let offline = LibraryStore(backgroundLoad:true)
        try await waitForOpen(offline)
        precondition(offline.choosingWorkspace && offline.workspaceIssue != nil && offline.workspaceURL == nil)
        do {
            _ = try IndexStorage.write([], from:saved)
            fatalError("禁止写入同名异库")
        } catch IndexStorage.StorageError.offline {}
        try id.write(to:idFile,options:.atomic)
        offline.openWorkspace()
        try await waitForOpen(offline)
        precondition(!offline.choosingWorkspace && offline.volumes.count == 2)
        let moved = home.appendingPathComponent("移开.cclibrary")
        try fm.moveItem(at:selected,to:moved)
        do {
            _ = try IndexStorage.write([], from:saved)
            fatalError("不能重建离线工作库")
        } catch IndexStorage.StorageError.primaryChanged {}
        precondition(!fm.fileExists(atPath:selected.path))
        try fm.moveItem(at:moved,to:selected)
        print("PASS mismatched ID and offline location block writes without creating an empty library")

        let newer = try IndexStorage.write(saved.volumes, from:saved)
        let stale = home.appendingPathComponent("已过期.cclibrary")
        do {
            try IndexStorage.backup(saved, to:stale)
            fatalError("不应备份过期目录")
        } catch IndexStorage.StorageError.primaryChanged {}
        precondition(!fm.fileExists(atPath:stale.path))
        do {
            _ = try IndexStorage.write([], from:saved)
            fatalError("不应覆盖其他进程写入的新版索引")
        } catch IndexStorage.StorageError.primaryChanged {}
        try StoreDB(catalog,create:true).execute("PRAGMA user_version=99")
        do {
            _ = try IndexStorage.reopen()
            fatalError("不应通过旧备份降级新版主库")
        } catch StoreFailure.newerVersion {}
        precondition(newer.volumes.count == 2)
        let unsupported = IndexStorage.load()
        precondition(unsupported.needsRecovery && !unsupported.hasBackup)
        do {
            _ = try IndexStorage.write([], from:unsupported, allowRecovery:true)
            fatalError("不应覆写新架构")
        } catch IndexStorage.StorageError.recoveryRequired {}
        let version = try StoreDB(catalog).number("PRAGMA user_version")
        precondition(version == 99)
        print("PASS stale writer and unknown future schema protected even with a valid backup")
    }
}
