import Foundation

enum PoolFilter: String, CaseIterable {
    case all = "全部", online = "在线", offline = "离线", lowSpace = "空间紧张"
}

enum PoolOrder: String, CaseIterable {
    case connected = "在线优先", name = "名称", free = "剩余最少", indexed = "索引最大", recent = "最近同步"
}

/// 容量和余量来自同一次扫描。文件夹索引可能与整盘重叠，不能再算一次卷容量。
struct PoolSpace {
    let capacity: Int64
    let free: Int64
    var used: Int64 { capacity - free }
    var fraction: Double { Double(used) / Double(capacity) }
    var isLow: Bool { free <= capacity / 10 }
    var usageText: String {
        // 不让取整跨过「满盘」或「空间紧张」的分界。
        let tenths = Int((fraction * 1000).rounded())
        if tenths == 1000 && free > 0 { return ">99.9%" }
        if tenths == 900 && !isLow { return "<90%" }
        if tenths == 0 && used > 0 { return "<0.1%" }
        return fraction.formatted(.percent.precision(.fractionLength(0...1)))
    }

    init?(_ volume: Volume) {
        guard let capacity = volume.deviceCapacity, let free = volume.freeSpace else { return nil }
        self.init(capacity: capacity, free: free)
    }

    init?(capacity: Int64, free: Int64) {
        guard capacity > 0, (0...capacity).contains(free) else { return nil }
        self.capacity = capacity
        self.free = free
    }
}

struct PoolSource: Identifiable {
    let volume: Volume
    let online: Bool
    var sharesName = false
    var id: Volume.ID { volume.id }
    var space: PoolSpace? { PoolSpace(volume) }

    func matches(_ filter: PoolFilter) -> Bool {
        switch filter {
        case .all: return true
        case .online: return online
        case .offline: return !online
        case .lowSpace: return space?.isLow == true
        }
    }
}

struct PoolInventory {
    let sources: [PoolSource]
    let visible: [PoolSource]
    let spaceCount: Int
    let capacity: Int64
    let free: Int64
    let indexed: Int64
    let items: Int

    /// 概览保留全部索引。只有物理空间统计需要从同一卷的多份记录中选取最新一份。
    private static func latestSpaces(_ subset: [PoolSource]) -> [PoolSpace] {
        var spaces: [PoolSpace] = []
        var byVolume: [String: [Volume]] = [:]
        for source in subset {
            guard let space = source.space else { continue }
            let volume = source.volume
            guard let uuid = volume.sourceIdentity?.volumeUUID.trimmingCharacters(in: .whitespacesAndNewlines),
                  !uuid.isEmpty else {
                // 同名、同路径的旧索引可能来自不同的盘。
                spaces.append(space)
                continue
            }
            byVolume[uuid.lowercased(), default: []].append(volume)
        }
        for records in byVolume.values {
            // 克隆盘可能沿用卷 UUID。如硬件序列号明确冲突，分开统计。
            let groups = Dictionary(grouping: records) {
                $0.deviceSerial.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            }
            let candidates = groups.keys.filter { !$0.isEmpty }.count > 1 ? Array(groups.values) : [records]
            for group in candidates {
                let latest = group.max {
                    $0.scannedAt == $1.scannedAt ? $0.id.uuidString < $1.id.uuidString : $0.scannedAt < $1.scannedAt
                }
                if let space = latest.flatMap(PoolSpace.init) { spaces.append(space) }
            }
        }
        return spaces
    }

    init(_ volumes: [Volume], online: (Volume) -> Bool, filter: PoolFilter, order: PoolOrder) {
        let nameCounts = volumes.reduce(into: [String: Int]()) { counts, volume in
            counts[volume.displayName, default: 0] += 1
        }
        let all = volumes.map {
            PoolSource(volume: $0, online: online($0), sharesName: nameCounts[$0.displayName, default: 0] > 1)
        }
        let subset = all.filter { $0.matches(filter) }
        sources = all
        visible = subset.sorted { a, b in
            switch order {
            case .connected:
                if a.online != b.online { return a.online }
            case .free:
                let lhs = a.space?.free, rhs = b.space?.free
                if lhs != rhs {
                    guard let lhs, let rhs else { return lhs != nil }
                    return lhs < rhs
                }
            case .indexed:
                if a.volume.totalBytes != b.volume.totalBytes { return a.volume.totalBytes > b.volume.totalBytes }
            case .recent:
                if a.volume.scannedAt != b.volume.scannedAt { return a.volume.scannedAt > b.volume.scannedAt }
            case .name: break
            }
            return a.volume.displayName.localizedStandardCompare(b.volume.displayName) == .orderedAscending
        }
        let spaces = Self.latestSpaces(subset)
        spaceCount = spaces.count
        capacity = spaces.reduce(0) { $0 + $1.capacity }
        free = spaces.reduce(0) { $0 + $1.free }
        indexed = subset.reduce(0) { $0 + $1.volume.totalBytes }
        items = subset.reduce(0) { $0 + $1.volume.itemCount }
    }

    func count(_ filter: PoolFilter) -> Int {
        sources.lazy.filter { $0.matches(filter) }.count
    }
}
