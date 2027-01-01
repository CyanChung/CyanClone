import Darwin
import Foundation

// 由 storage-scale.sh 调用。每盘 100 × 10,000 个合成文件，只创建索引，不创建媒体文件。
// 计时覆盖优化编译的存储和浏览代码，不含 SwiftUI 绘制、物理硬盘扫描或清理系统缓存。
@main
struct StorageScale {
    static let folders = 100
    static let clips = 10_000
    static let files = folders * clips
    static let nodes = files + folders + 1
    static let marker = "归档验收尾帧"
    static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    static func report(_ label: String, since start: TimeInterval) {
        let ms = (now - start) * 1_000
        var usage = rusage()
        precondition(getrusage(RUSAGE_SELF, &usage) == 0)
        print(label, String(format: "%.3f ms, peakRSS %.1f MiB", ms, Double(usage.ru_maxrss) / 1_048_576))
        fflush(stdout)
    }

    // 不同盘和行使用不同标识。每盘的序号 0 留给卷本身，1 留给根节点。
    static func id(_ disk: Int, _ ordinal: Int) -> UUID {
        let n = UInt32(ordinal).bigEndian
        return withUnsafeBytes(of: n) { bytes in
            UUID(uuid: (0x43, 0x59, 0x41, 0x4E, 0, 0, 0x40, 0, 0x80, 0, 0, UInt8(disk),
                        bytes[0], bytes[1], bytes[2], bytes[3]))
        }
    }

    static func title(_ disk: Int) -> String { String(format: "模拟盘%02d", disk) }
    static func folderName(_ index: Int) -> String { String(format: "项目%03d", index) }

    static let suffixes: [(String, String)] = {
        let kinds = [("采访", "mov"), ("航拍", "mp4"), ("场记", "pdf"), ("收音", "wav"), ("镜头", "mxf")]
        return (1...clips).map { index in
            let (name, ext) = kinds[index % kinds.count]
            return ("\(100_000 + index)_\(name).\(ext)", ext)
        }
    }()

    static func volume(_ disk: Int, home: URL) -> Volume {
        let name = title(disk)
        var directories = [Node]()
        var ordinal = 1
        var total: Int64 = 0
        for number in 1...folders {
            let folder = folderName(number)
            let prefix = "相机01_\(folder)_"
            ordinal += 1
            let directory = Node(id: id(disk, ordinal), name: folder, kind: .folder)
            var children = [Node]()
            children.reserveCapacity(clips)
            for (suffix, ext) in suffixes {
                ordinal += 1
                let size = Int64(100_000 + ordinal * 37)
                let filename = ordinal == nodes ? "\(prefix)110000_\(marker).mov" : prefix + suffix
                children.append(Node(id: id(disk, ordinal), name: filename, kind: .file, size: size,
                                     total: size, mtime: 1_730_000_000 + Double(ordinal), ext: ext))
                directory.total += size
            }
            directory.setNameSortedChildren(children)
            directories.append(directory)
            total += directory.total
        }
        let root = Node(id: id(disk, 1), name: name, kind: .folder, total: total)
        root.setNameSortedChildren(directories)
        return Volume(id: id(disk, 0), name: name, path: home.appendingPathComponent(name).path,
                      scannedAt: Date(timeIntervalSince1970: 1_740_000_000 + Double(disk)), maxDepth: 2,
                      fileCount: files, folderCount: folders, totalBytes: total, root: root)
    }

    // 可选的快速造数，不衡量扫描或建索引吞吐。只改独立副本，每条 UUID 第 12 字节都是盘号。
    // 根不入文件名索引，其他名字和先序行号都不变，因此可以原样保留这份盘自己的全文索引。
    static func copyVolume(_ disk: Int, from template: Volume, home: URL, file: URL) throws -> Volume {
        let name = title(disk)
        try FileManager.default.copyItem(at: template.root.snapshot!.url, to: file)
        do {
            let db = try StoreDB(file, create: true)
            let hex = String(format: "%02X", disk)
            try db.execute("""
                BEGIN IMMEDIATE;
                UPDATE nodes SET uuid = CAST(substr(uuid,1,11) || X'\(hex)' || substr(uuid,13) AS BLOB);
                """)
            guard try db.number("SELECT changes()") == Int64(nodes) else { throw StoreFailure.invalid }
            try db.execute("UPDATE nodes SET name='\(name)' WHERE id=1; COMMIT")
        }
        var next = template
        next.id = id(disk, 0)
        next.name = name
        next.customName = ""
        next.deviceModel = "模板副本"
        next.path = home.appendingPathComponent(name).path
        next.root = try DiskSnapshot(url: file, temporary: true).root()
        return next
    }

    static func verify(_ volumes: [Volume], home: URL) {
        precondition(volumes.count <= 80 && Set(volumes.compactMap { $0.root.snapshot?.url }).count == volumes.count)
        for (i, volume) in volumes.enumerated() {
            let disk = i + 1
            precondition(volume.id == id(disk, 0) && volume.root.id == id(disk, 1) &&
                         volume.path == home.appendingPathComponent(title(disk)).path &&
                         volume.fileCount == files && volume.folderCount == folders &&
                         volume.root.snapshot != nil && volume.root.childCount == folders &&
                         volume.root.indexedFiles == Int64(files), "测试数据与预期不符，停止写入")
        }
    }

    static func seed(_ target: Int, home: URL) throws {
        let reuse = ProcessInfo.processInfo.environment["CYAN_SCALE_COPY"] == "1"
        var stored = IndexStorage.load()
        precondition(stored.warning == nil && stored.volumes.count <= target)
        verify(stored.volumes, home: home)
        while stored.volumes.count < target {
            let disk = stored.volumes.count + 1
            let start = now
            // 每批只保留新盘的内存树。前序卷必须走已落库的快照复用路径。
            stored = try autoreleasepool {
                if reuse, let template = stored.volumes.first {
                    let fm = FileManager.default
                    let staging = home.appendingPathComponent("copy-\(UUID())", isDirectory: true)
                    try fm.createDirectory(at: staging, withIntermediateDirectories: false)
                    defer { try? fm.removeItem(at: staging) }
                    let next = try copyVolume(disk, from: template, home: home,
                                              file: staging.appendingPathComponent("snapshot.sqlite"))
                    return try IndexStorage.write(stored.volumes + [next], from: stored)
                }
                let next = volume(disk, home: home)
                return try IndexStorage.write(stored.volumes + [next], from: stored)
            }
            precondition(stored.volumes.count == disk)
            verify(stored.volumes, home: home)
            report("seed \(disk)/\(target)M", since: start)
        }
    }

    @MainActor static func measure(_ target: Int, home: URL) async {
        print("Benchmark \(target * files) files, \(target * nodes) nodes, \(target) independent volumes")
        let launch = now
        let store = LibraryStore()
        report("LibraryStore.init", since: launch)
        precondition(store.errorMessage == nil && store.volumes.count == target)
        verify(store.volumes, home: home)
        let originalSnapshots = store.volumes.map { $0.root.snapshot?.url }
        let copies = store.volumes.filter { $0.deviceModel == "模板副本" }.count
        print("合成目录结构与文件名分布相同。逐盘构建 \(target - copies) 份，改写 UUID 的独立副本 \(copies) 份。")

        let last = store.volumes[target - 1]
        let browse = now
        let folder = store.browserChildren(of: last.root)[folders - 1]
        let items = store.browserChildren(of: folder)
        precondition(folder.name == folderName(folders) && items.count == clips)
        precondition(items[0].id == id(target, nodes - clips + 1))
        report("browse first row of 10,000", since: browse)
        let seek = now
        precondition(items[clips - 1].id == id(target, nodes))
        report("seek last row", since: seek)

        store.searchScopeOverride = .all
        for (text, expected) in [(marker, target), ("采访", LibraryStore.searchResultLimit), ("未命中的文件名", 0)] {
            store.searchText = text
            let start = now
            let rows = await store.searchInteractively(store.currentSearchRequest, debounce: false)
            report("search \(text), hits \(rows?.count ?? -1)", since: start)
            guard let rows, rows.count == expected, store.errorMessage == nil else {
                fatalError(store.errorMessage ?? "搜索结果与预期不符")
            }
            if text == marker {
                let expectedIDs = Set((1...target).map { id($0, nodes) })
                precondition(Set(rows.map(\.id)) == expectedIDs)
                precondition(rows.allSatisfy { $0.parentPath == folderName(folders) && $0.ancestors.count == 2 })
            }
        }

        store.showPool()
        let switchStart = now
        let choices = store.driveChoices()
        let candidates = DriveChoice.matches(choices, query: title(target))
        precondition(choices.count == target && candidates.map(\.id) == [last.id])
        store.switchDrive(to: candidates[0], fromRoot: true)
        precondition(store.selectedVolumeID == last.id && store.currentFolder === last.root)
        report("build switcher, match last drive and open root", since: switchStart)
        store.enter(folder)
        if target > 1 { store.selectVolume(store.volumes[0].id) }
        let resumed = DriveChoice.matches(store.driveChoices(), query: title(target) + " " + folderName(folders))
        precondition(resumed.count == 1 && resumed[0].canResume)
        store.switchDrive(to: resumed[0], fromRoot: false)
        precondition(store.currentFolder?.id == folder.id)
        store.searchText = "采访"
        store.searchKind = .video
        _ = await store.searchInteractively(store.currentSearchRequest, debounce: false)
        store.nextSearchPage()
        let second = store.currentSearchRequest
        guard let page = await store.searchInteractively(second, debounce: false),
              let hit = page.last, second.page == 2 else { fatalError("无法取得第二页") }
        store.jump(to: hit)
        precondition(store.canReturnToSearch && store.selectedNode === hit.node)
        let back = now
        store.goBack()
        precondition(store.currentSearchRequest == second && store.takeRestoredSearchResult(for:second) == hit.resultID)
        precondition(store.cachedHits(for: second)?.last?.node === hit.node && store.currentFolder?.id == folder.id)
        report("restore cached search page 2 and result", since: back)
        store.searchText = ""

        let label = last.customName.isEmpty ? "验收归档" : ""
        let rename = now
        store.renameVolume(last, to: label)
        report("rename one volume", since: rename)
        let reloaded = IndexStorage.load()
        precondition(store.errorMessage == nil && reloaded.warning == nil &&
                     reloaded.volumes.count == target && reloaded.volumes.last?.customName == label)
        verify(reloaded.volumes, home: home)
        precondition(originalSnapshots == reloaded.volumes.map { $0.root.snapshot?.url })
        print("PASS \(target)M")
    }

    @MainActor static func main() async throws {
        let args = CommandLine.arguments
        let env = ProcessInfo.processInfo.environment
        guard args.count == 4, let target = Int(args[2]), [1, 10, 80].contains(target),
              let fixed = env["CFFIXED_USER_HOME"], fixed == env["HOME"] else {
            fatalError("请用 Tests/storage-scale.sh 运行")
        }
        let base = URL(fileURLWithPath: args[3], isDirectory: true).resolvingSymlinksInPath()
        let home = base.appendingPathComponent("home", isDirectory: true)
        let token = try String(contentsOf: base.appendingPathComponent(".cyan-scale"), encoding: .utf8)
        guard token == "CyanClone-scale-v1\n", URL(fileURLWithPath: fixed).resolvingSymlinksInPath().path == home.path,
              home.resolvingSymlinksInPath().path == home.path,
              IndexStorage.indexURL.resolvingSymlinksInPath().path.hasPrefix(home.path + "/") else {
            fatalError("索引路径未隔离，拒绝运行")
        }
        switch args[1] {
        case "count":
            let loaded = IndexStorage.load()
            precondition(loaded.warning == nil && loaded.volumes.count <= target)
            verify(loaded.volumes, home: home)
            print(loaded.volumes.count)
        case "seed": try seed(target, home: home)
        case "measure": await measure(target, home: home)
        default: fatalError("未知操作")
        }
    }
}
