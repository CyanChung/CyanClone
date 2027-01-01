import Foundation

@main
struct PoolInventoryTests {
    @MainActor static func main() throws {
        let fm = FileManager.default
        guard let directory = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],
              IndexStorage.support.path.hasPrefix(directory + "/"),
              !fm.fileExists(atPath: IndexStorage.support.path) else { fatalError("需要空白测试目录") }

        func sample(_ name: String, _ capacity: Int64, _ free: Int64, _ size: Int64, folder: Bool = false) -> Volume {
            let root = Node(name: name, kind: .folder, total: size,
                            children: [Node(name: "sample.mov", kind: .file, size: size, total: size)])
            return Volume(name: name, path: directory + "/" + name,
                          scannedAt: Date(timeIntervalSince1970: Double(size)), maxDepth: 5,
                          fileCount: 1, folderCount: 0, totalBytes: size, capacity: capacity,
                          freeSpace: free, scope: folder ? .folder : .device, root: root)
        }
        let low = sample("Drive 10", 1000, 100, 215)
        let ordinary = sample("Drive 2", 2000, 201, 760)
        let full = sample("Drive 1", 1000, 0, 650)
        let folder = sample("Folder", 1000, 0, 30, folder: true)
        let unknown = sample("Missing", 0, 0, 12)
        // 早期索引可能只有总容量。迁移、再次读取和导出时都不能把缺失的余量解释成满盘。
        var missingFree = sample("Legacy", 4000, 0, 60)
        missingFree.freeSpace = nil
        let legacyRecord = try JSONEncoder().encode(missingFree)
        let legacyFields = try JSONSerialization.jsonObject(with: legacyRecord) as! [String: Any]
        precondition(legacyFields["freeSpace"] == nil)
        let decoded = try JSONDecoder().decode(Volume.self, from: legacyRecord)
        precondition(decoded.deviceCapacity == 4000 && decoded.freeSpace == nil && PoolSpace(decoded) == nil)
        let pair = PoolInventory([decoded,full], online: { _ in false }, filter: .all, order: .free)
        precondition(pair.spaceCount == 1 && pair.capacity == 1000 && pair.count(.lowSpace) == 1)
        precondition(pair.visible.map(\.id) == [full.id,decoded.id])
        let all = [low, ordinary, full, folder, unknown]
        let broken = sample("Bad", 100, 110, 1)
        precondition(PoolSpace(broken) == nil && PoolSpace(folder) == nil && PoolSpace(unknown) == nil)
        precondition(PoolSpace(full)?.fraction == 1 && PoolSpace(low)?.isLow == true)
        precondition(PoolSpace(sample("A", 10000, 1, 1))?.usageText == ">99.9%")
        precondition(PoolSpace(sample("B", 10000, 1001, 1))?.usageText == "<90%")
        precondition(PoolSpace(sample("C", 10000, 9999, 1))?.usageText == "<0.1%")
        precondition(PoolSpace(ordinary)?.usageText != PoolSpace(low)?.usageText)

        // 扫描同一卷两次，保留两个入口和不同的扫描历史，但只合计一次容量。
        var older = low
        older.sourceIdentity = IndexedSourceIdentity(volumeUUID: "ABC-001", rootFileID: nil)
        var newer = ordinary
        newer.sourceIdentity = IndexedSourceIdentity(volumeUUID: "abc-001", rootFileID: 3)
        newer.deviceSerial = "SN-1"
        var incomplete = missingFree
        incomplete.scannedAt = .distantFuture
        incomplete.sourceIdentity = older.sourceIdentity
        let repeated = PoolInventory([newer,older,incomplete], online: { _ in false }, filter: .all, order: .name)
        precondition(repeated.visible.count == 3 && repeated.items == 3 && repeated.spaceCount == 1)
        precondition(repeated.free == 201 && repeated.capacity == 2000)
        let filtered = PoolInventory([older,newer], online: { $0.id == older.id }, filter: .online, order: .recent)
        precondition(filtered.free == 100 && filtered.capacity == 1000)
        older.deviceSerial = "SN-2"
        let clones = PoolInventory([older,newer], online: { _ in true }, filter: .all, order: .free)
        precondition(clones.spaceCount == 2 && clones.capacity == 3000)
        var unverified = low
        unverified.id = UUID()
        let samePath = PoolInventory([unverified,low], online: { _ in false }, filter: .all, order: .name)
        precondition(samePath.spaceCount == 2 && samePath.capacity == 2000)
        precondition(samePath.visible.allSatisfy(\.sharesName))
        unverified.customName = "Studio"
        let distinct = PoolInventory([unverified, low], online: { _ in true }, filter: .all, order: .name)
        precondition(!distinct.visible.contains(where: \.sharesName))
        print("PASS: usage precision, repeated scans, filtered totals, distinct hardware and unknown identities")
        func view(_ filter: PoolFilter, _ order: PoolOrder) -> PoolInventory {
            PoolInventory(all, online: { $0.id == ordinary.id || $0.id == folder.id }, filter: filter, order: order)
        }
        let inventory = view(.all, .connected)
        precondition(inventory.spaceCount == 3 && inventory.capacity == 4000 && inventory.free == 301)
        let dial = PoolSpace(capacity: inventory.capacity, free: inventory.free)
        precondition(dial?.used == 3699 && dial?.isLow == true && dial?.fraction == 3699.0 / 4000)
        let noSpace = PoolInventory([folder, decoded], online: { _ in false }, filter: .all, order: .name)
        precondition(PoolSpace(capacity: noSpace.capacity, free: noSpace.free) == nil)
        precondition(PoolSpace(capacity: 100, free: -1) == nil && PoolSpace(capacity: 100, free: 101) == nil)
        precondition(PoolSpace(capacity: 100, free: 100)?.fraction == 0)
        print("PASS: pool dial data, incomplete snapshots, invalid and empty drives")
        precondition(inventory.indexed == 1667 && inventory.items == 5)
        precondition(inventory.count(.online) == 2 && inventory.count(.offline) == 3 && inventory.count(.lowSpace) == 2)
        precondition(inventory.visible.map(\.online) == [true,true,false,false,false])
        precondition(view(.all,.free).visible.map(\.id) == [full.id,low.id,ordinary.id,folder.id,unknown.id])
        precondition(view(.all,.recent).visible.first?.id == ordinary.id)
        precondition(view(.all,.indexed).visible.last?.id == unknown.id)
        precondition(view(.all,.name).visible.prefix(3).map(\.id) == [full.id,ordinary.id,low.id])
        let connected = view(.online,.name)
        precondition(connected.free == 201 && connected.capacity == 2000 && connected.indexed == 790)
        let lowSpace = view(.lowSpace,.free)
        precondition(lowSpace.capacity == 2000 && lowSpace.free == 100 && lowSpace.items == 2)

        try fm.createDirectory(at: IndexStorage.support, withIntermediateDirectories: true)
        try JSONEncoder().encode(LibraryFile(volumes: all + [missingFree])).write(to: IndexStorage.legacyURL)
        try fm.createDirectory(atPath: ordinary.path, withIntermediateDirectories: true)
        let library = LibraryStore()
        library.showPool()
        var studio = sample("DRIVE 1", 2000, 90, 200)
        studio.customName = "Café 演示盘"
        studio.deviceModel = "Samsung X5"
        studio.deviceSerial = "SN-1107"
        studio.folderCount = 80_000_000
        let choices = [DriveChoice(low, online: false, location: []),
                       DriveChoice(studio, online: true, location: ["项目", "西岸"]),
                       DriveChoice(folder, online: false, location: ["Drive 1"])]
        func results(_ term: String) -> [Volume.ID] {
            DriveChoice.matches(choices, query: term).map(\.id)
        }
        precondition(results(" \t\n") == choices.map(\.id))
        precondition(results("ＤＲＩＶＥ １") == [studio.id, low.id, folder.id])
        precondition(results("cafe 在线 西岸") == [studio.id])
        precondition(results("演示盘 X5 1107 项目/西岸") == [studio.id])
        precondition(results("文件夹 离线") == [folder.id] && results("离线 1107").isEmpty)
        precondition(choices[1].count == 80_000_001)
        checkDriveHints(studio)
        library.poolFilter = .online
        library.searchText = "正在搜"
        let available = library.driveChoices()
        precondition(available.count == 6 && library.searchText == "正在搜")
        var replacement = low
        replacement.root = Node(name: "替换", kind: .folder, children: [])
        library.switchDrive(to: DriveChoice(replacement, online: false, location: []), fromRoot: false)
        precondition(library.screen == .pool && library.searchText == "正在搜")
        library.switchDrive(to: available.first { $0.id == low.id }!, fromRoot: false)
        precondition(library.screen == .browser && library.selectedVolumeID == low.id)
        precondition(library.lastPoolVolumeID == low.id && library.searchText.isEmpty && library.poolFilter == .online)
        library.showPool()
        print("PASS: drive switch matches names, aliases, location, hardware and status, ignores stale roots and respects pool filters")
        library.poolOrder = .free
        library.poolFilter = .lowSpace
        let table = library.currentExportTable(recursive: false)
        precondition(table.rows.count == 2 && table.rows.allSatisfy { $0.count == table.columns.count })
        precondition(table.rows.map { $0[0].plainText } == [full.name,low.name])
        precondition(table.rows[1].last?.plainText == "100")
        library.poolFilter = .online
        precondition(library.poolInventory.visible.map(\.id) == [ordinary.id])
        try fm.removeItem(atPath: ordinary.path)
        library.refreshConnections()
        precondition(library.poolInventory.visible.isEmpty && library.currentExportTable(recursive:false).rows.isEmpty)
        library.poolFilter = .all
        let exported = library.currentExportTable(recursive:false)
        precondition(exported.rows.count == 6 && exported.rows.suffix(3).allSatisfy { $0.last?.plainText == "" })
        let legacyRow = exported.rows.first { $0.first?.plainText == missingFree.name }!
        precondition(legacyRow[2].plainText == "4000" && legacyRow[3].plainText.isEmpty && legacyRow.last?.plainText == "")
        let reloaded = LibraryStore()
        let migrated = reloaded.volumes.first { $0.id == missingFree.id }!
        precondition(migrated.root.snapshot != nil && migrated.freeSpace == nil && migrated.deviceCapacity == 4000)
        precondition(reloaded.poolInventory.count(.lowSpace) == 2)
        print("PASS: legacy free space stays unknown after SQLite migration and export, distinct from full disks")
        print("PASS: pool totals, availability, filters, sorting, low space, reconnection and matching export")
    }

    private static func checkDriveHints(_ sample: Volume) {
        var drive = sample
        drive.path = "/Volumes/DRIVE 1"
        drive.deviceSerial = "PRIVATE-1107"
        let item = DriveChoice(drive, online: true, location: ["项目", "西岸"])
        precondition(DriveChoice.matches([item], query: "ＣＡＦＥ 西岸").first?.clue == "")
        let original = DriveChoice.matches([item], query: "ｄｒｉｖｅ 演示盘").first!
        precondition(original.clue.contains(drive.name))
        let hardware = DriveChoice.matches([item], query: "ｘ５ private-1107").first!
        precondition(hardware.clue.contains(drive.deviceModel) && hardware.clue.contains("1107"))
        precondition(!hardware.clue.contains("PRIVATE") && item.clue.isEmpty)

        // 两个序列号仅尾号相同，且上次目录不同。临时筛选或重排不能改变各自编号。
        var twin = drive
        twin.id = UUID()
        twin.deviceSerial = "HIDDEN-1107"
        var short = drive
        short.id = UUID()
        short.deviceSerial = "Q9ZX"
        var different = drive
        different.id = UUID()
        different.path = "/Volumes/Another"
        let raw = [item, DriveChoice(twin, online: false, location: []),
                   DriveChoice(short, online: true, location: []),
                   DriveChoice(different, online: false, location: [])]
        let rows = DriveChoice.distinguishing(raw)
        let reversed = DriveChoice.distinguishing(Array(raw.reversed()))
        precondition(rows.map(\.id) == raw.map(\.id))
        precondition(rows.map(\.distinction) == reversed.reversed().map(\.distinction))
        precondition(rows[3].distinction.isEmpty && Set(rows.prefix(3).map(\.distinction)).count == 3)
        precondition(rows.prefix(2).allSatisfy {
            $0.distinction.contains("1107") && !$0.distinction.contains("PRIVATE") && !$0.distinction.contains("HIDDEN")
        })
        let matching = DriveChoice.matches(rows, query: "演示盘 1107")
        precondition(matching.map(\.id) == [drive.id, twin.id, different.id])
        precondition(matching[0].clue.isEmpty && matching[1].clue.isEmpty && matching[2].clue.contains("1107"))
        let filtered = DriveChoice.matches(rows, query: "离线 hidden-1107")
        precondition(filtered.count == 1 && filtered.first?.distinction == rows[1].distinction)
        let shortMatch = DriveChoice.matches(rows, query: short.deviceSerial).first!
        precondition(shortMatch.id == short.id && !shortMatch.clue.isEmpty)
        precondition(!shortMatch.clue.contains(short.deviceSerial) && !shortMatch.distinction.contains(short.deviceSerial))
        print("PASS: folded drive clues, masked serials, stable same-path disambiguation and filtered ordering")
    }
}
