import Foundation

@main
struct PoolAnalysisTests {
    @MainActor static func main() async throws {
        func file(_ name: String, _ bytes: Int64) -> Node {
            Node(name: name, kind: .file, size: bytes, total: bytes)
        }
        let small = (1...25).map { file("小项\($0)", Int64($0)) }
        let branch = Node(name: "二级", kind: .folder, total: 1000, children: [file("镜头", 1000), file("空文件", 0)])
        let big = Node(name: "一级", kind: .folder, total: 4000, children: [branch, file("声音", 3000)])
        let link = Node(name: "链接", kind: .symlink)
        let root = Node(name: "盘", kind: .folder, total: 4325, children: small + [big, link])
        root.linkParents()
        let bytes = try await PoolAnalysis(metric: .bytes).read(root)
        let files = try await PoolAnalysis(metric: .files).read(root)
        precondition(bytes.value == 4325 && files.value == 28)
        precondition(bytes.children.count == 11 && bytes.children.last?.value == 136)
        precondition(bytes.children.last?.remainderParent === root)
        precondition(bytes.children.first?.node === big && files.children.first?.value == 3)
        precondition(root.children?.first === small.first)
        for result in [bytes, files] {
            precondition(result.children.reduce(0) { $0 + $1.value } == result.value)
            let sectors = PoolGeometry.rings(result)
            precondition(Set(sectors.map(\.id)).count == sectors.count)
            precondition(Set(sectors.map(\.band)) == [0,1,2])
            let top = sectors.filter { $0.band == 0 }
            let sum = top.reduce(0.0) { $0 + ($1.end - $1.start) }
            precondition(abs(sum - 2 * .pi) < 1e-9)
            for size in [CGSize(width: 1000, height: 200), CGSize(width: 90, height: 700)] {
                let bounds = CGRect(origin: .zero, size: size)
                let rects = PoolGeometry.tiles(result.children, in: bounds)
                for (index, rect) in rects.enumerated() {
                    let area = rect.width * rect.height / (size.width * size.height)
                    let ratio = Double(result.children[index].value) / Double(result.value)
                    precondition(abs(area - ratio) < 1e-9 && rect.minY >= 0 && rect.minX >= 0)
                    precondition(rect.maxX <= bounds.maxX + 1e-9 && rect.maxY <= bounds.maxY + 1e-9)
                }
            }
        }
        let empty = try await PoolAnalysis(metric: .bytes).read(Node(name: "空", kind: .folder))
        precondition(empty.children.isEmpty && PoolGeometry.rings(empty).isEmpty)
        precondition(PoolChartFocus(root: empty, selection: nil, rings: true) == nil)
        try await checkFocus()
        print("PASS: complete totals, three levels, remainder, zero-sized files, symlinks and proportional layout")
        let large = Node(name: "大目录", kind: .folder, children: (1...100_000).map { file("clip\($0)", Int64($0)) })
        for metric in PoolMetric.allCases {
            let start = ContinuousClock.now
            let result = try await PoolAnalysis(metric: metric).read(large)
            precondition(result.children.count == 11)
            precondition(result.value == (metric == .bytes ? 5_000_050_000 : 100_000))
            print("PASS: 100,000 entries, \(metric), \(start.duration(to: .now))")
        }
        let task = Task { @MainActor in try await PoolAnalysis(metric: .files).read(large) }
        task.cancel()
        do {
            _ = try await task.value
            fatalError("Cancelled work completed")
        } catch is CancellationError {
            print("PASS: cancellation")
        }
    }

    @MainActor private static func checkFocus() async throws {
        func folder(_ label: String, _ nodes: [Node]) -> Node {
            Node(name: label, kind: .folder, total: nodes.reduce(0) { $0 + $1.total }, children: nodes)
        }
        let files = (1...9).map { Node(name: "素材\($0)", kind: .file, total: Int64($0)) }
        let sub = folder("外景", files)
        let part = folder("纪录片", [sub, Node(name:"工程", kind: .file, total: 18)])
        let root = folder("影像归档", [part, Node(name:"交付", kind:.file, total: 80)])
        root.linkParents()
        let chart = try await PoolAnalysis(metric: .bytes).read(root)
        let third = PoolChartFocus(root: chart, selection: .item(files.last!.id), rings: true)!
        precondition(third.group == 1 && third.index == 0 && third.nested)
        precondition(third.ancestors.map(\.name) == ["纪录片", "外景"] && third.parent.node === sub)
        precondition(third.sibling(-1).id == third.item.id && third.sibling(1).node === files[7])
        let remainder = PoolChartFocus(root: chart, selection: .remainder(sub.id), rings: true)!
        precondition(remainder.item.remainderParent === sub && remainder.sibling(1).id == remainder.item.id)
        let mapped = PoolChartFocus(root: chart, selection: third.item.id, rings: false)!
        precondition(mapped.item.node === part && !mapped.nested && mapped.index == 1)
        let missing = PoolChartFocus(root: chart, selection: .item(UUID()), rings: true)!
        precondition(missing.index == 0 && !missing.nested && missing.parent.id == chart.id)
        let sectors = PoolGeometry.rings(chart)
        for size in [180.0, 277.0, 460.0] {
            let layout = RingLayout(size: size, levels: 3)
            let mid = size / 2
            precondition(layout.hit(CGPoint(x:mid, y:mid), in: sectors) == nil)
            precondition(layout.hit(.zero, in:sectors) == nil)
            precondition(layout.hit(CGPoint(x:mid + layout.core + layout.step, y:mid), in:sectors) == nil)
            for sector in sectors {
                let angle = (sector.start + sector.end) / 2
                let radius = (layout.inner(sector.band) + layout.outer(sector.band)) / 2
                let point = CGPoint(x: mid + radius * cos(angle), y: mid + radius * sin(angle))
                precondition(layout.hit(point, in:sectors)?.id == sector.id)
            }
        }
        let nearFull = PoolSlice(id:.item(part.id), node:part, name:part.name, value:9999)
        precondition(nearFull.share(of: 10000) == ">99.9%" && nearFull.share(of: 9999) == "100.0%")
        print("PASS: concentric chart hits, same-level navigation, remainder, map selection and percentage boundaries")
    }
}
