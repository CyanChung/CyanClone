import Foundation
import CoreGraphics
import SQLite3

enum PoolMetric: String, CaseIterable, Sendable {
    case bytes, files

    var title: String { self == .bytes ? "容量" : "文件数" }

    func text(_ value: Int64) -> String {
        self == .bytes ? Fmt.bytes(value) : "\(Fmt.count(Int(value))) 个"
    }
}

/// 只保留绘图需要的分支。合并项沿用所属目录的标识，方便视图切换后继续选中。
struct PoolSlice: Identifiable {
    enum ID: Hashable {
        case item(Node.ID)
        case remainder(Node.ID)
    }

    let id: ID
    let node: Node?
    let name: String
    let value: Int64
    var children: [PoolSlice] = []
    var remainderParent: Node?

    /// 只在已绘制的三层数据中找路径，不打开目录，也不读取额外的快照节点。
    fileprivate func branch(to target: ID) -> [PoolSlice]? {
        if id == target { return [self] }
        for child in children {
            if let found = child.branch(to: target) { return [self] + found }
        }
        return nil
    }

    func share(of total: Int64) -> String {
        guard value > 0, total > 0 else { return "0%" }
        let percent = 100 * Double(value) / Double(total)
        if value < total, percent >= 99.95 { return ">99.9%" }
        return percent < 0.1 ? "<0.1%" : String(format: "%.1f%%", percent)
    }
}

/// 同一选中路径驱动图表、右侧同级列表和方向键。地图只显示一级时，保留环图的原选择。
struct PoolChartFocus {
    let group: Int
    let parent: PoolSlice
    let item: PoolSlice
    let ancestors: [PoolSlice]
    let index: Int
    var nested: Bool { !ancestors.isEmpty }

    init?(root: PoolSlice, selection: PoolSlice.ID?, rings: Bool) {
        guard let first = root.children.first else { return nil }
        let branch = selection.flatMap { root.branch(to: $0) }?.dropFirst() ?? []
        let top = branch.first ?? first
        group = root.children.firstIndex { $0.id == top.id } ?? 0
        let trail = rings ? Array(branch.dropLast()) : []
        ancestors = trail
        let list = trail.last ?? root
        parent = list
        let chosen = rings ? branch.last ?? top : top
        item = chosen
        index = list.children.firstIndex { $0.id == chosen.id } ?? 0
    }

    func sibling(_ step: Int) -> PoolSlice {
        parent.children[min(parent.children.count - 1, max(0, index + step))]
    }
}

/// 图表和原气泡卡共用的有界排名，不改动 Finder 目录的排序，也不复制整层数组。
struct PoolRanking {
    let limit: Int
    private(set) var top: [PoolSlice] = []
    private(set) var total: Int64 = 0
    private(set) var count = 0

    mutating func add(_ node: Node, value: Int64, children: [PoolSlice] = []) {
        guard value > 0 else { return }
        let sum = total.addingReportingOverflow(value)
        total = sum.overflow ? .max : sum.partialValue
        count += 1
        if top.count == limit, let last = top.last,
           value < last.value || (value == last.value && node.name >= last.name) { return }
        let index = top.firstIndex { $0.value < value || ($0.value == value && $0.name > node.name) } ?? top.count
        top.insert(PoolSlice(id: .item(node.id), node: node, name: node.name,
                             value: value, children: children), at: index)
        if top.count > limit { top.removeLast() }
    }

    func slices(in parent: Node) -> [PoolSlice] {
        Self.grouped(top, count: count, total: total, in: parent)
    }

    static func grouped(_ top: [PoolSlice], count: Int, total: Int64, in parent: Node) -> [PoolSlice] {
        guard count > top.count else { return top }
        let rest = top.reduce(total) { max(0, $0 - $1.value) }
        guard rest > 0 else { return top }
        return top + [PoolSlice(id: .remainder(parent.id), node: nil,
                                name: "其他 \(Fmt.count(count - top.count)) 项", value: rest, remainderParent: parent)]
    }
}

/// 只查当前目录及图表实际展开的分支。后台传回行号与汇总，保持前台节点的对象标识。
private struct DiskPool: Sendable {
    struct Item: Sendable {
        let rowID: Int64
        let value: Int64
        let branch: DiskPool?
    }

    let total: Int64
    let count: Int
    let top: [Item]

    static func read(_ snapshot: DiskSnapshot, rowID: Int64, files: Int64?,
                     limits: [Int]) throws -> DiskPool {
        try Task.checkCancellation()
        let db = try StoreDB(snapshot.url)
        sqlite3_progress_handler(db.db, 1024, { _ in Task.isCancelled ? 1 : 0 }, nil)
        // 并列时与 PoolRanking 的 Swift 字符串排序一致，包括预组和分解的重音字符。
        guard sqlite3_create_collation(db.db, "pool_name", SQLITE_UTF8, nil, { _, na, a, nb, b in
            let lhs = String(decoding: UnsafeRawBufferPointer(start: a, count: Int(na)), as: UTF8.self)
            let rhs = String(decoding: UnsafeRawBufferPointer(start: b, count: Int(nb)), as: UTF8.self)
            return lhs == rhs ? 0 : lhs < rhs ? -1 : 1
        }) == SQLITE_OK else { throw db.error() }

        func query(_ id: Int64, fileCount: Int64?, level: Int) throws -> DiskPool {
            try Task.checkCancellation()
            let field = fileCount == nil ? "total" : "file_count"
            let source = "FROM nodes WHERE parent_id=? AND \(field)>0"
            // 容量按可画出的正数子项求和，文件数直接用写入快照时计算好的子树计数。
            let sum = fileCount == nil ? ",coalesce(sum(total),0)" : ""
            let stats = try db.query("SELECT count(*)\(sum) \(source)", [id])
            guard try stats.next() else { throw StoreFailure.invalid }
            let total = try fileCount ?? stats.integer(1)
            let count = Int(try stats.integer(0))
            var top: [Item] = []
            if count > 0 {
                let items = try db.query("""
                    SELECT id,\(field),child_count \(source)
                    ORDER BY \(field) DESC,name COLLATE pool_name,id LIMIT ?
                    """, [id, Int64(limits[level])])
                while try items.next() {
                    let row = try items.integer(0)
                    let value = try items.integer(1)
                    var branch: DiskPool?
                    if level + 1 < limits.count, try items.integer(2) > 0 {
                        branch = try query(row, fileCount: fileCount == nil ? nil : value, level: level + 1)
                    }
                    top.append(Item(rowID: row, value: value, branch: branch))
                }
            }
            return DiskPool(total: total, count: count, top: top)
        }
        return try query(rowID, fileCount: files, level: 0)
    }

    @MainActor
    func slices(in folder: Node, snapshot: DiskSnapshot) throws -> [PoolSlice] {
        let selected = try top.map { item -> PoolSlice in
            try Task.checkCancellation()
            let node = try snapshot.node(item.rowID, parent: folder)
            let children = try item.branch?.slices(in: node, snapshot: snapshot) ?? []
            return PoolSlice(id: .item(node.id), node: node, name: node.name,
                             value: item.value, children: children)
        }
        return PoolRanking.grouped(selected, count: count, total: total, in: folder)
    }
}

@MainActor
final class PoolAnalysis {
    let metric: PoolMetric
    private var deadline = ContinuousClock.now.advanced(by: .milliseconds(4))
    private var visited = 0

    init(metric: PoolMetric) { self.metric = metric }

    func read(_ folder: Node, card: Bool = false) async throws -> PoolSlice {
        try Task.checkCancellation()
        let limits = card ? [6] : [10, 6, 4]
        guard let snapshot = folder.snapshot else {
            return try await readTree(folder, level: 0, limits: limits)
        }
        let rowID = folder.rowID
        let files = metric == .files ? folder.indexedFiles : nil
        let worker = Task.detached(priority: .utility) {
            try DiskPool.read(snapshot, rowID: rowID, files: files, limits: limits)
        }
        do {
            let result = try await withTaskCancellationHandler {
                try await worker.value
            } onCancel: { worker.cancel() }
            try Task.checkCancellation()
            return PoolSlice(id: .item(folder.id), node: folder, name: folder.name,
                             value: result.total, children: try result.slices(in: folder, snapshot: snapshot))
        } catch {
            try Task.checkCancellation()
            snapshot.report(error)
            throw error
        }
    }

    /// 兼容旧索引和未落盘的目录树，仍然可以按文件数汇总所有后代。
    private func readTree(_ folder: Node, level: Int, limits: [Int]) async throws -> PoolSlice {
        try Task.checkCancellation()
        var ranking = PoolRanking(limit: level < limits.count ? limits[level] : 0)
        var files: Int64 = 0
        for child in folder.children ?? [] {
            visited += 1
            if visited.isMultiple(of: 512), ContinuousClock.now >= deadline {
                try await Task.sleep(for: .milliseconds(1))
                deadline = ContinuousClock.now.advanced(by: .milliseconds(4))
            }
            if metric == .bytes {
                ranking.add(child, value: child.total)
            } else if child.kind == .file {
                files += 1
                if level < limits.count { ranking.add(child, value: 1) }
            } else if child.isFolder {
                let branch = try await readTree(child, level: level + 1, limits: limits)
                files += branch.value
                if level < limits.count { ranking.add(child, value: branch.value, children: branch.children) }
            }
        }
        var slices = ranking.slices(in: folder)
        if metric == .bytes && level + 1 < limits.count {
            for index in slices.indices {
                guard let child = slices[index].node, child.isFolder, child.childCount > 0 else { continue }
                let sub = try await readTree(child, level: level + 1, limits: limits)
                slices[index].children = sub.children
            }
        }
        return PoolSlice(id: .item(folder.id), node: folder, name: folder.name,
                         value: metric == .bytes ? ranking.total : files, children: slices)
    }
}

enum PoolGeometry {
    /// 沿长边二分，每次选择最接近权重中点的切口。小格子不强加最小宽度。
    static func tiles(_ slices: [PoolSlice], in bounds: CGRect) -> [CGRect] {
        var result: [CGRect] = []
        func split(_ items: ArraySlice<PoolSlice>, in rect: CGRect) {
            guard items.count > 1 else {
                if !items.isEmpty { result.append(rect) }
                return
            }
            let total = items.reduce(0.0) { $0 + Double($1.value) }
            var cut = items.startIndex + 1
            var weight = Double(items[items.startIndex].value)
            while cut < items.endIndex - 1 {
                let next = weight + Double(items[cut].value)
                guard abs(total / 2 - next) < abs(total / 2 - weight) else { break }
                weight = next
                cut += 1
            }
            let wide = rect.width >= rect.height
            let span = (wide ? rect.width : rect.height) * (weight / max(1, total))
            let parts = rect.divided(atDistance: span, from: wide ? .minXEdge : .minYEdge)
            split(items[..<cut], in: parts.slice)
            split(items[cut...], in: parts.remainder)
        }
        split(slices[...], in: bounds)
        return result
    }

    struct Sector: Identifiable {
        let item: PoolSlice
        let start, end: Double
        let band, group, sibling: Int
        var id: PoolSlice.ID { item.id }
    }

    static func rings(_ root: PoolSlice) -> [Sector] {
        var sectors: [Sector] = []
        func add(_ parent: PoolSlice, from start: Double, to end: Double, band: Int, group: Int?) {
            guard !parent.children.isEmpty else { return }
            let total = parent.children.reduce(0.0) { $0 + Double($1.value) }
            var angle = start
            for (index, item) in parent.children.enumerated() {
                let next = min(end, angle + (end - start) * Double(item.value) / max(1, total))
                sectors.append(Sector(item: item, start: angle, end: next, band: band,
                                      group: group ?? index, sibling: index))
                add(item, from: angle, to: next, band: band + 1, group: group ?? index)
                angle = next
            }
        }
        add(root, from: -.pi / 2, to: 1.5 * .pi, band: 0, group: nil)
        return sectors
    }
}

// 环宽、间隔、标签与指针命中共用同一组尺寸。间隔以点为单位，避免外圈缝隙比内圈更粗。
struct RingLayout {
    let size: CGFloat
    let radius: CGFloat
    let core: CGFloat
    let step: CGFloat
    let spacing: CGFloat

    init(size: CGFloat, levels: Int) {
        self.size = size
        radius = max(0, size / 2 - 2)
        core = radius * 0.40
        step = (radius - core) / CGFloat(max(1, levels))
        spacing = min(2.2, step * 0.08)
    }

    func inner(_ band: Int) -> CGFloat { core + CGFloat(band) * step + spacing / 2 }
    func outer(_ band: Int) -> CGFloat { inner(band) + step - spacing }

    func gap(_ sector: PoolGeometry.Sector) -> CGFloat {
        let span = sector.end - sector.start
        if span >= .pi * 2 - 1e-10 { return 0 }
        let middle = inner(sector.band) + (step - spacing) / 2
        return min(spacing / max(1, middle) / 2, span * 0.10)
    }

    func hit(_ point: CGPoint, in sectors: [PoolGeometry.Sector]) -> PoolSlice? {
        let x = point.x - size / 2, y = point.y - size / 2
        let distance = hypot(x, y)
        guard distance > core, distance < radius, step > 0 else { return nil }
        let band = Int((distance - core) / step)
        guard distance >= inner(band), distance <= outer(band) else { return nil }
        let angle = atan2(y, x)
        let normalized = angle < -.pi / 2 ? angle + 2 * .pi : angle
        return sectors.first {
            $0.band == band && normalized >= $0.start + gap($0) && normalized < $0.end - gap($0)
        }?.item
    }
}
