import Foundation

@main
struct SortedPagingTests {
    @MainActor private static func settle(_ library: LibraryStore) async throws {
        for _ in 0..<5000 {
            if !library.isSortingDirectory { return }
            try await Task.sleep(nanoseconds:2_000_000)
        }
        fatalError("目录排序超时")
    }

    private static func compare(_ actual: BrowserNodes, with expected: [Node]) {
        precondition(actual.isPaged && !actual.isSorting && actual.count == expected.count)
        for index in actual.indices {
            let row = actual[index]
            precondition(row.id == expected[index].id, "分页顺序错误 \(index)")
            if index.isMultiple(of:251) || index == actual.count - 1 {
                precondition(actual.index(of:row) == index, "行号反查错误 \(index)")
            }
        }
    }

    @MainActor static func main() async throws {
        let fm = FileManager.default
        guard let temporary = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],
              IndexStorage.indexURL.path.hasPrefix(temporary + "/"),
              try fm.contentsOfDirectory(atPath:temporary).isEmpty else { fatalError("需要空白测试目录") }
        let path = URL(fileURLWithPath:temporary).appendingPathComponent("影像")
        let clips = path.appendingPathComponent("片段")
        var expectedSizes: [UUID:Int64] = [:]
        var records = [Node]()
        let count = ProcessInfo.processInfo.environment["CYAN_SORT_BENCH"] == "1" ? 100_000 : 4097
        for i in (0..<count).reversed() {
            let name = (i.isMultiple(of:23) ? "." : "") + "视频\(i)"
            let date = Double(i % 241 - 120) + Double(i % 3) / 10
            if i > 0 && i <= 15 {
                let actual = (i * 73) % 311
                let dir = clips.appendingPathComponent(name)
                try fm.createDirectory(at:dir, withIntermediateDirectories:true)
                try Data(repeating:5, count:actual).write(to:dir.appendingPathComponent("sample"))
                let partial = Node(name:name, kind:.folder, total:Int64(i * 11), partial:true,
                                   mtime:date, truncated:true)
                expectedSizes[partial.id] = Int64(actual)
                records.append(partial)
            } else {
                let size = i == 99 ? Int64(1) << 52 : Int64(i % 181) - 1
                records.append(Node(name:name, kind:.file, size:size, total:size, mtime:date))
            }
        }
        let total = records.reduce(Int64(0)) { $0 + max(0,$1.total) }
        let child = Node(name:"片段", kind:.folder, total:total, partial:true, children:records)
        let root = Node(name:"影像", kind:.folder, total:total, children:[child])
        let volume = Volume(name:root.name, path:path.path, scannedAt:.now, maxDepth:3,
                            fileCount:count-15, folderCount:16, totalBytes:total, scope:.folder, root:root)
        let library = LibraryStore()
        try await library.adoptImportedVolumes([volume])
        let folder = library.volumes[0].root.children![0]
        let visible = records.filter { !$0.isHiddenName }
        let clock = ContinuousClock()
        library.setSort(.size)
        let started = clock.now
        let pending = library.browserChildren(of:folder)
        let first = pending[0]
        let response = started.duration(to:clock.now)
        precondition(first.name == "视频1" && pending.isSorting && library.isSortingDirectory)
        library.selectOnly(first)
        try await settle(library)
        let sorting = started.duration(to:clock.now)
        compare(pending, with:visible.sorted { Node.compare($0,$1,key:.size,ascending:true) })
        precondition(pending[pending.index(of:first)!] === first && library.selectedNode === first)
        print("PASS size sort \(count) entries, initial page \(response), ready \(sorting)")

        for (position, original) in records.enumerated() where original.isFolder {
            let node = try folder.snapshot!.node(Int64(position + 3), parent:folder)
            precondition(node.id == original.id)
            await library.ensureExactSize(for:node)
            precondition(library.measurement(for:node)?.bytes == expectedSizes[node.id])
        }
        let adjusted = visible.sorted {
            let a = expectedSizes[$0.id] ?? $0.total, b = expectedSizes[$1.id] ?? $1.total
            return a == b ? Node.nameIsOrdered($0,$1) : a < b
        }
        compare(pending, with:adjusted)
        for (offset, row) in adjusted.enumerated() where row.isFolder {
            let current = pending[offset]
            precondition(pending.index(of:current) == offset && library.measurement(for:current)?.bytes == expectedSizes[row.id])
            precondition(current.total == row.total)
        }
        library.setSort(.size)
        let descending = library.browserChildren(of:folder)
        try await settle(library)
        compare(descending, with:Array(adjusted.reversed()))
        library.selectOnly(descending[253])
        library.pick(descending[258], in:descending, additive:false, range:true)
        precondition(library.selectedNodes == Array(descending[253...258]))
        print("PASS exact sizes, cache eviction, persisted totals, descending and cross-page selection")

        library.setSort(.date)
        let stale = library.browserChildren(of:folder)
        precondition(stale.isSorting)
        library.showHidden = true
        _ = library.browserChildren(of:folder)
        library.setSort(.date)
        let dated = library.browserChildren(of:folder)
        try await settle(library)
        compare(dated, with:records.sorted { Node.compare($0,$1,key:.date,ascending:false) })
        let hidden = dated.first(where:\.isHiddenName)!
        library.showHidden = false
        let filtered = library.browserChildren(of:folder)
        try await settle(library)
        compare(filtered, with:visible.sorted { Node.compare($0,$1,key:.date,ascending:false) })
        precondition(filtered.index(of:hidden) == nil && !stale.isSorting)
        library.setSort(.date)
        let ascending = library.browserChildren(of:folder)
        try await settle(library)
        compare(ascending, with:visible.sorted { Node.compare($0,$1,key:.date,ascending:true) })
        print("PASS dates, natural tie breaks, hidden rows, stale order cancellation")
    }
}
