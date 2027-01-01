import Foundation

// 通过 zsh Tests/run.sh 在空白的临时目录中执行。
@main
struct ScanHistoryTests {
    private static func sample(_ second: Int, id: UUID) -> Volume {
        var children = (1...15).map { Node(name: "d\($0)", kind: .folder, total: Int64($0), children: []) }
        children.append(Node(name: "文件", kind: .file, size: 100, total: 100))
        let root = Node(name: "fixture", kind: .folder, total: 220, children: children)
        return Volume(id: id, name: "fixture", path: "/offline/fixture",
                      scannedAt: Date(timeIntervalSince1970: TimeInterval(second)), maxDepth: 3,
                      fileCount: 1, folderCount: 15, totalBytes: 220, scope: .folder, root: root)
    }

    @MainActor static func main() async throws {
        let fm = FileManager.default
        guard let testRoot = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],
              IndexStorage.support.path.hasPrefix(testRoot + "/"),
              !fm.fileExists(atPath: IndexStorage.support.path) else {
            fatalError("需要全新的临时 CFFIXED_USER_HOME")
        }
        let legacy = IndexStorage.legacyURL
        try fm.createDirectory(at: IndexStorage.support, withIntermediateDirectories: true)
        let id = UUID()
        let old = sample(1, id: id)
        let legacyData = try JSONEncoder().encode(LibraryFile(version: 1, volumes: [old]))
        try legacyData.write(to: legacy, options: .withoutOverwriting)
        let store = LibraryStore()
        let url = IndexStorage.indexURL
        precondition(url.deletingLastPathComponent().pathExtension == "cclibrary")
        precondition(store.volumes.first?.root.snapshot?.temporary == false)
        precondition(store.volumes.first?.root.id == old.root.id)
        let baseline = store.history(for: old)
        precondition(baseline.count == 1 && baseline[0].directories?.count == 12)
        precondition(baseline[0].directories?["d4"] == 4 && baseline[0].directories?["d3"] == nil)
        let afterLoad = try Data(contentsOf: legacy)
        precondition(afterLoad == legacyData)
        store.enter(store.volumes[0].root.children![0])
        store.goBack()
        precondition(store.canGoForward)
        let refreshed = sample(2, id: id)
        try await store.adoptImportedVolumes([refreshed])
        precondition(store.history(for: refreshed).count == 2 && !store.canGoForward)
        store.renameVolume(refreshed, to: "归档")
        precondition(store.history(for: refreshed).count == 2)
        print("PASS old baseline, top 12, import, rename and forward navigation")

        var loaded = IndexStorage.load()
        var second = sample(100, id: UUID())
        second.path = "/offline/other"
        for tick in 3...32 {
            loaded = try IndexStorage.write([sample(tick, id: id), second], from: loaded)
        }
        let retained = IndexStorage.load().scanHistory.filter { $0.volumeID == id }
        precondition(retained.count == 24 && retained.first?.scannedAt.timeIntervalSince1970 == 9)
        precondition(loaded.scanHistory.count == 25)
        var changed = sample(33, id: id)
        changed.maxDepth += 1
        loaded = try IndexStorage.write([changed, second], from: loaded)
        precondition(loaded.scanHistory.count == 2)
        changed.path = "/offline/changed"
        changed.scannedAt.addTimeInterval(1)
        loaded = try IndexStorage.write([changed, second], from: loaded)
        precondition(loaded.scanHistory.count == 2)
        let other = LibraryStore()
        other.enter(other.volumes[0].root.children![0])
        other.goBack()
        other.removeVolume(changed)
        precondition(!other.canGoForward && other.selectedVolumeID == second.id && other.history(for: changed).isEmpty)
        precondition(IndexStorage.load().scanHistory.count == 1)
        try await other.adoptImportedVolumes([old])
        precondition(other.selectedVolumeID == old.id && other.history(for: old).count == 1)
        print("PASS shared CLI storage, 24-record per-volume limit, reset on depth or path change, removal")

        let partial = Node(name: "未知", kind: .folder, partial: true, truncated: true)
        let empty = Node(name: "空", kind: .folder, children: [])
        let merged = sample(42, id: id)
        merged.root.children = [partial, empty, Node(name: "素材", kind: .folder, total: 220, partial: true)]
        var prior = ScanHistoryEntry(old)
        prior.directories = nil
        var latest = ScanHistoryEntry(merged)
        latest.directories = nil
        let snapshots = ScanHistoryEntry.reconciled([prior, latest], with: [merged])
        precondition(snapshots.first?.directories == nil && snapshots.last?.directories == ["素材": 220, "空": 0])
        print("PASS v1.33 history migration, unmeasured folders distinct from empty ones")

        let decoder = JSONDecoder()
        for invalid in ["{}", "{\"version\":1}", "{\"version\":2,\"volumes\":null}", "{\"version\":3,\"volumes\":[]}"] {
            precondition((try? decoder.decode(LibraryFile.self, from: Data(invalid.utf8))) == nil)
        }
        let current = IndexStorage.load()
        let original = try Data(contentsOf: url)
        do {
            _ = try IndexStorage.write([old, old], from: current)
            fatalError("不应接受重复索引标识")
        } catch DecodingError.dataCorrupted {}
        let unchanged = try Data(contentsOf: url)
        precondition(original == unchanged)
        try Data("{}".utf8).write(to: url, options: .atomic)
        let fallback = IndexStorage.load()
        precondition(fallback.hasBackup && fallback.needsRecovery && fallback.volumes.first?.id == second.id)
        do {
            _ = try IndexStorage.write([], from: fallback)
            fatalError("不应覆盖损坏的主索引")
        } catch IndexStorage.StorageError.recoveryRequired {}
        print("PASS invalid JSON shape, duplicate identity, protected fallback")

        _ = try IndexStorage.write(fallback.volumes, from: fallback, allowRecovery: true)
        let recovered = try IndexStorage.reopen()
        precondition(!recovered.needsRecovery && recovered.volumes.map(\.id) == [second.id])
        let saved = try fm.contentsOfDirectory(at: recovered.directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("index.unreadable-") }
        let preserved = try saved.map { try Data(contentsOf: $0) }
        precondition(preserved == [Data("{}".utf8)])
        try checkStreamingScan(in: URL(fileURLWithPath: testRoot).appendingPathComponent("scan-parity"))
        let sampleURL = URL(fileURLWithPath: testRoot).appendingPathComponent("indexed")
        let clips = sampleURL.appendingPathComponent("clips")
        try fm.createDirectory(at: clips, withIntermediateDirectories: true)
        try Data([1, 2]).write(to: clips.appendingPathComponent("first.mov"))
        let live = LibraryStore()
        live.startScan(url: sampleURL, depth: 3)
        await waitForScan(live)
        let local = live.selectedVolume!
        precondition(live.history(for: local).first?.directories == ["clips": 2])
        live.enter(local.root.children![0])
        live.goBack()
        precondition(live.canGoForward)
        try Data([3]).write(to: clips.appendingPathComponent("second.mov"))
        live.rescan(local, confirm: false, allowLegacyBinding: false)
        await waitForScan(live)
        precondition(live.errorMessage == nil && !live.canGoForward)
        let history = LibraryStore().history(for: local)
        precondition(history.compactMap { $0.directories?["clips"] } == [2, 3])
        let afterRescan = try Data(contentsOf: legacy)
        precondition(afterRescan == legacyData)
        print("PASS two real scans of isolated folder, persisted 2 → 3 bytes and cleared stale forward stack")
    }

    private static func checkStreamingScan(in root: URL) throws {
        let fm = FileManager.default
        let clips = root.appendingPathComponent("素材/片段")
        let library = root.appendingPathComponent("归档.CCLibrary")
        for directory in [clips, library, root.appendingPathComponent("空目录")] {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        try Data([0]).write(to: root.appendingPathComponent(".hidden"))
        try Data([1, 2]).write(to: clips.appendingPathComponent("采访2.mov"))
        try Data([3, 4, 5]).write(to: clips.appendingPathComponent("采访10.mov"))
        try Data([6]).write(to: library.appendingPathComponent("index.sqlite"))
        try fm.createSymbolicLink(at: clips.appendingPathComponent("循环"), withDestinationURL: root)

        func compare(_ tree: Node, _ disk: Node) {
            precondition(tree.name == disk.name && tree.kind == disk.kind && tree.ext == disk.ext)
            precondition(tree.total == disk.total && tree.size == disk.size && tree.mtime == disk.mtime)
            precondition(tree.truncated == disk.truncated && tree.partial == disk.partial)
            precondition(tree.hasChildrenList == disk.hasChildrenList && tree.childCount == disk.childCount)
            guard let children = tree.children else { return }
            let ranked = disk.snapshot!.children(of: disk, clause: "ORDER BY sort_rank")
            precondition(ranked.count == children.count)
            for (left, right) in zip(children, ranked) {
                precondition(right.parent === disk)
                compare(left, right)
            }
        }

        for (depth, limit) in [(1, 100), (2, 100), (3, 100), (3, 0), (3, 3)] {
            let tree = try Scanner.scanVolume(at: root, depth: depth, nodeLimit: limit)
            let disk = try Scanner.scanVolume(at: root, depth: depth, nodeLimit: limit, streamToDisk: true)
            precondition(tree.root.snapshot == nil && disk.root.snapshot?.temporary == true)
            precondition(tree.hitLimit == disk.hitLimit && disk.hitLimit == (limit < 7))
            precondition(tree.unreadablePath == nil && disk.unreadablePath == nil)
            precondition(tree.folderCount == disk.folderCount && tree.fileCount == disk.fileCount)
            precondition(tree.totalBytes == disk.totalBytes && disk.root.indexedFiles == Int64(tree.fileCount))
            compare(tree.root, disk.root)
            if depth == 3 && limit == 100 {
                precondition(disk.totalBytes == 6 && disk.fileCount == 3 && disk.folderCount == 3)
                precondition(disk.root.itemCount() == 7 && !disk.root.partial)
            }
        }
        let measured = Scanner.measure(at: root)
        precondition(measured.complete && measured.bytes == 6)
        print("PASS memory/SQLite scan parity, natural order, depth and node limits, symlinks and .cclibrary exclusion")
    }

    @MainActor private static func waitForScan(_ store: LibraryStore) async {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(10))
        while store.scanState != nil && clock.now < deadline { try? await Task.sleep(for: .milliseconds(5)) }
        precondition(store.scanState == nil && store.errorMessage == nil)
    }
}
