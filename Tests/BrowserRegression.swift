import Foundation

// 使用新建临时目录作为 CFFIXED_USER_HOME，禁止读写日常使用的索引。
@main
struct BrowserRegression {
    @MainActor
    static func main() async throws {
        let fm = FileManager.default
        guard let temporary = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] else {
            fatalError("请用 mktemp -d 创建独立测试目录并设置 CFFIXED_USER_HOME")
        }
        let sandbox = URL(fileURLWithPath: temporary, isDirectory: true).resolvingSymlinksInPath()
        let index = IndexStorage.indexURL.resolvingSymlinksInPath()
        guard index.path.hasPrefix(sandbox.path + "/"),
              try fm.contentsOfDirectory(atPath: sandbox.path).isEmpty else {
            fatalError("必须使用空白的临时索引目录")
        }
        let directory = sandbox.appendingPathComponent("测量测试")
        let nested = directory.appendingPathComponent("父/子")
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        for n in 0..<520 {
            try Data([42]).write(to: nested.appendingPathComponent("\(n)"))
        }
        let source = Node(name: "测量测试", kind: .folder, total: 11, partial: true, children: [
            Node(name: "父", kind: .folder, partial: true, children: [
                Node(name: "子", kind: .folder, partial: true, truncated: true)
            ]),
            Node(name: "小文件", kind: .file, size: 10, total: 10),
            Node(name: ".隐藏", kind: .file, size: 1, total: 1)
        ])
        source.linkParents()
        let fixture = Volume(name: source.name, path: directory.path, scannedAt: .now, maxDepth: 2,
                             fileCount: 2, folderCount: 2, totalBytes: 11, scope: .folder, root: source)
        let library = LibraryStore()
        precondition(library.volumes.isEmpty)
        try await library.adoptImportedVolumes([fixture])
        library.measureChildren(of: nil)
        let volume = library.volumes[0]
        let root = volume.root
        precondition(root !== source && root.id == source.id && root.snapshot?.temporary == false)
        let children = root.children!
        precondition(children.map(\.id) == source.children!.map(\.id))
        let parent = children[0], file = children[1], hidden = children[2]
        let child = parent.children![0]
        precondition(child.truncated && child.parent === parent && parent.parent === root)
        library.setSort(.size)
        precondition(library.visibleChildren(of: root).first === parent)
        library.measureChildren(of: root, timeLimit: 0)
        for _ in 0..<1000 {
            if library.measurement(for: parent) != nil { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        precondition(library.measurement(for: parent)?.complete == false)
        await library.ensureExactSize(for: parent)
        await library.ensureExactSize(for: child)
        precondition(library.measurement(for: parent)?.bytes == 520)
        precondition(library.measurement(for: child)?.bytes == 520)
        precondition(library.measurement(for: parent)?.complete == true)
        precondition(parent.total == 0 && child.total == 0 && parent.partial && child.partial)
        precondition(root.total == 11 && volume.totalBytes == 11)
        precondition(library.visibleChildren(of: root) == [file, parent])
        library.showHidden = true
        precondition(library.visibleChildren(of: root) == [hidden, file, parent])
        library.replaceSelection([parent, file])
        precondition(library.selectionDetails.bytes == 530 && !library.selectionDetails.pending)
        library.renameVolume(volume, to: "回归测试")
        let saved = IndexStorage.load()
        precondition(saved.warning == nil && saved.volumes.count == 1 && saved.volumes[0].customName == "回归测试")
        let previous = saved.volumes[0].root
        precondition(previous !== root && previous.id == root.id && previous.snapshot?.url == root.snapshot?.url)
        precondition(previous.total == 11 && previous.partial)
        let copy = previous.children!.first { $0.id == parent.id }!
        precondition(copy.total == 0 && copy.partial && library.measurement(for: copy) == nil)
        print("PASS: timeout retry, parent/child measurements, sorting, selection and persisted snapshot")

        // 侧栏的硬盘池与单盘共用一个选中位置，但切回硬盘池时不应清空原目录。
        library.openVolume(volume, at: parent)
        library.inspectorVisible = true
        library.searchText = "小文件"
        library.showPool()
        precondition(library.screen == .pool && library.selectedVolumeID == volume.id)
        precondition(library.searchText.isEmpty && !library.inspectorVisible)
        library.selectVolume(volume.id)
        precondition(library.screen == .browser && library.currentFolder === parent && library.inspectorVisible)
        precondition(library.currentTitle == parent.name)
        library.searchText = "小文件"
        let choices = library.driveChoices()
        let choice = DriveChoice.matches(choices, query: "回归 父").first!
        precondition(choice.canResume && choice.path == directory.appendingPathComponent("父").path)
        library.switchDrive(to: choice, fromRoot: false)
        precondition(library.currentFolder === parent && library.searchText.isEmpty)
        library.selectOnly(child)
        library.switchDrive(to: choice, fromRoot: true)
        precondition(library.currentFolder === root && library.currentTitle == "回归测试")
        precondition(library.selectedNodes.isEmpty && library.columnChain.isEmpty && library.lastLocationNames(for: volume).isEmpty)
        print("PASS: switch to current drive, continue from a folder or explicitly reset to root")
        library.openVolume(volume)
        print("PASS: pool navigation clears search and preserves the selected drive, directory and inspector")

        // 展开列表里的父子行也按显示顺序相连。分栏则必须在列边界处结束。
        let rows = [parent, child, file, hidden]
        func check(_ index: Int, _ above: Bool, _ below: Bool, in order: [Node]) {
            precondition(library.isSelected(order[index].id))
            let highlight = BrowserRowSelection(at: index, in: order, isSelected: library.isSelected)
            precondition(highlight.joinsPrevious == above && highlight.joinsNext == below)
        }
        library.selectOnly(file)
        check(2, false, false, in: rows)
        library.pick(parent, in: rows, additive: false, range: true)
        check(0, false, true, in: rows)
        check(1, true, true, in: rows)
        check(2, true, false, in: rows)
        check(0, false, false, in: [child])
        library.pick(child, in: rows, additive: true, range: false)
        check(0, false, false, in: rows)
        check(2, false, false, in: rows)
        check(1, true, false, in: [parent, file, hidden])
        library.pick(child, in: rows, additive: true, range: false)
        check(1, true, true, in: rows)
        library.replaceSelection([file, parent, hidden])
        check(0, false, false, in: rows)
        check(2, false, true, in: rows)
        check(3, true, false, in: rows)
        library.replaceSelection([hidden, parent, file])
        precondition(library.selectedNode === file)
        library.replaceSelection([])
        library.pick(child, in: rows, additive: false, range: true)
        precondition(library.selectedNodes == [parent, child])
        library.clearSelection()
        print("PASS: contiguous selection, toggle gaps, visible ordering, column boundaries and marquee")

        // 重新发布乱序目录。搜索遵循快照先序，浏览按自然名称排序，两种顺序互不影响。
        let nodes = (0..<100_000).reversed().map { Node(name: "片段-\($0)-片段.mov", kind: .file) }
        let dot = Node(name: ".采访", kind: .file)
        let large = Node(name: "冷目录", kind: .folder, children: nodes + [dot])
        var incoming = library.volumes[0]
        incoming.root = Node(name: root.name, kind: .folder, children: [large])
        incoming.fileCount = nodes.count + 1
        incoming.folderCount = 1
        incoming.totalBytes = 0
        incoming.scannedAt = .now
        try await library.adoptImportedVolumes([incoming])
        let current = library.volumes[0].root
        let folder = current.children![0]
        precondition(folder.id == large.id && folder !== large && folder.snapshot != nil)
        precondition(folder.childCount == incoming.fileCount && folder.indexedFiles == Int64(incoming.fileCount))
        library.setSort(.name)
        library.searchText = "片段-"
        let hits = await library.searchInteractively(library.currentSearchRequest, debounce: false)
        precondition(hits?.count == LibraryStore.searchResultLimit)
        precondition(hits?.map(\.id) == nodes.prefix(LibraryStore.searchResultLimit).map(\.id))
        precondition(hits?.first?.node.parent === folder && hits?.first?.ancestors == [current, folder])
        precondition(hits?.first?.displayPath == "回归测试 › 冷目录")
        let reopened = LibraryStore()
        precondition(reopened.search(library.searchText).map(\.id) == hits?.map(\.id))
        for query in ["采", "采访"] {
            precondition(library.search(query).map(\.id) == [dot.id])
        }
        precondition(library.search("９９９９９-片段.ＭＯＶ").map(\.id) == [nodes[0].id])
        precondition(library.search("不存在的片段名").isEmpty && library.searchFailure == nil)

        library.showHidden = false
        let pages = library.browserChildren(of: folder)
        precondition(pages.isPaged && pages.count == nodes.count)
        let first = pages[0]
        for position in [0, 255, 256, 511, 512, 65_537, 99_999] {
            let item = pages[position]
            precondition(item.id == nodes[nodes.count - 1 - position].id && pages.index(of: item) == position)
        }
        precondition(pages[99_999] === hits?.first?.node)
        for position in stride(from: 0, through: 4096, by: 256) { _ = pages[position] }
        precondition(pages[0] === first)
        library.selectOnly(pages[254])
        library.pick(pages[258], in: pages, additive: false, range: true)
        precondition(library.selectedNodes == Array(pages[254...258]))
        let joined = BrowserRowSelection(at: 256, in: pages, isSelected: library.isSelected)
        precondition(joined.joinsPrevious && joined.joinsNext)
        checkColumnMarquee(pages)
        library.setSort(.name)
        let descending = library.browserChildren(of: folder)
        precondition(descending.isPaged && descending[0] === hits?.first?.node)
        precondition(descending[99_999] === first && descending.index(of: first) == 99_999)
        library.showHidden = true
        let all = library.browserChildren(of: folder)
        let hiddenMatch = library.search("采访")[0].node
        precondition(all.count == incoming.fileCount && pages.index(of: hiddenMatch) == nil)
        precondition(all[all.index(of: hiddenMatch)!] === hiddenMatch)
        precondition(folder.snapshot?.children(of: folder, clause: "ORDER BY id LIMIT 1").first === hits?.first?.node)
        print("PASS: natural order paging, hidden rows, reverse lookup, cache eviction and cross-page selection")

        // 让每个相邻字对都命中索引，但完整词不命中，强制后台复核十万行以检测主线程响应。
        library.searchText = "片段-片段"
        let clock = ContinuousClock()
        var ticks: [ContinuousClock.Instant] = []
        let pulse = Task { @MainActor in
            while !Task.isCancelled {
                ticks.append(clock.now)
                try? await Task.sleep(for: .milliseconds(5))
            }
        }
        let start = clock.now
        let miss = await library.searchInteractively(library.currentSearchRequest, debounce: false)
        pulse.cancel()
        precondition(miss?.isEmpty == true && ticks.count > 1)
        let elapsed = start.duration(to: clock.now)
        let gap = zip([start] + ticks, ticks + [clock.now]).map { $0.duration(to: $1) }.max()!
        library.searchText = "过期搜索"
        let old = library.currentSearchRequest
        let outdated = Task { @MainActor in await library.searchInteractively(old) }
        try await Task.sleep(for: .milliseconds(10))
        library.searchText = "片段-99999"
        let stale = await outdated.value
        precondition(stale == nil)
        let latest = await library.searchInteractively(library.currentSearchRequest, debounce: false)
        precondition(latest?.map(\.id) == [nodes[0].id] && library.searchFailure == nil)
        print("PASS: 100,000 entries, no directory resort, 800 cap, short Chinese and full-width search, CLI parity, stale request rejected. Full miss \(elapsed), longest main-actor heartbeat gap \(gap)")

        // 从同一份数据包导出的两份目录可能保留相同节点编号。快速切盘后只应实测新盘。
        let otherDirectory = sandbox.appendingPathComponent("另一块盘")
        let otherNested = otherDirectory.appendingPathComponent("父/子")
        try fm.createDirectory(at: otherNested, withIntermediateDirectories: true)
        try Data([1, 2, 3]).write(to: otherNested.appendingPathComponent("另一份素材"))
        var other = try JSONDecoder().decode(Volume.self, from: JSONEncoder().encode(fixture))
        other.id = UUID()
        other.path = otherDirectory.path
        other.name = "另一块盘"
        library.searchText = ""
        try await library.adoptImportedVolumes([fixture, other])
        let one = library.volumes.first { $0.id == fixture.id }!
        let two = library.volumes.first { $0.id == other.id }!
        let firstFolder = one.root.children!.first!, secondFolder = two.root.children!.first!
        precondition(firstFolder.id == secondFolder.id && firstFolder !== secondFolder)
        let targetChild = secondFolder.children!.first!
        library.openVolume(two, at: secondFolder)
        library.openVolume(one, at: firstFolder)
        let destination = library.driveChoices().first { $0.id == two.id }!
        library.switchDrive(to: destination, fromRoot: false)
        precondition(library.currentFolder === secondFolder)
        for _ in 0..<1000 {
            if library.measurement(for: targetChild)?.complete == true { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        precondition(library.measurement(for: targetChild)?.bytes == 3)
        precondition(library.measurement(for: firstFolder.children!.first!) == nil)
        print("PASS: quick switch between duplicate folder IDs measures the destination only")
    }

    private static func checkColumnMarquee(_ nodes: BrowserNodes) {
        let rows = Array(nodes.prefix(4))
        let h = ColumnMarquee.rowHeight
        func top(_ index: Int) -> CGFloat { ColumnMarquee.top + CGFloat(index) * h }
        func center(_ index: Int) -> CGFloat { top(index) + h / 2 }

        // 从下方空白上拖，末项跟随指针。拖回空白时选区清空。
        var up = ColumnMarquee(startY: center(6), keeping: [])
        precondition(up.change(to: top(5), in: rows) == [])
        precondition(up.change(to: top(1), in: rows) == [rows[3], rows[2], rows[1]])
        precondition(up.change(to: top(4), in: rows) == [])
        precondition(up.range(to: -10, count: 0).isEmpty)

        // ⌘ 加选只合并本次命中，边界不多选，回缩保留起拖前的选择。
        let base = [rows[0], rows[2]]
        var add = ColumnMarquee(startY: center(1), keeping: base)
        precondition(add.change(to: top(4), in: rows) == base + [rows[1], rows[3]])
        precondition(add.change(to: top(3), in: rows) == base + [rows[1]])
        precondition(add.change(to: top(3) - 1, in: rows) == nil)
        add.invalidateRange()
        let reordered = [rows[0], rows[3], rows[2], rows[1]]
        precondition(add.change(to: top(3) - 1, in: reordered) == base + [rows[3]])

        // 可视区高两行，停在中间时上下各能带入一行，首尾停止。
        func target(_ pointer: CGFloat, _ first: Int) -> Int? {
            ColumnMarquee.scrollTarget(pointer: pointer, offset: top(first), height: 2 * h, count: rows.count)
        }
        precondition(target(0, 1) == 0 && target(2 * h, 1) == 3 && target(h, 1) == nil)
        precondition(target(0, 0) == nil && target(2 * h, 2) == nil)

        var deep = ColumnMarquee(startY: center(99_994), keeping: [])
        precondition(deep.change(to: top(100_001), in: nodes) == Array(nodes.suffix(6)))
        var across = ColumnMarquee(startY: center(255), keeping: [])
        precondition(across.change(to: center(257), in: nodes) == Array(nodes[255...257]))
        precondition(across.change(to: center(4096), in: nodes) == Array(nodes[255...4096]))
        precondition(across.change(to: top(257), in: nodes) == Array(nodes[255...256]))
        precondition(across.change(to: top(253), in: nodes) == Array(nodes[253...255].reversed()))
        print("PASS: column marquee direction, blank space, additive retraction, scroll edges and deep rows")
    }
}
