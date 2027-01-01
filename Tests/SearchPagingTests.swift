import Foundation

@main
struct SearchPagingTests {
    @MainActor static func main() async throws {
        let fm = FileManager.default
        guard let path = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] else {
            fatalError("需要独立的临时 CFFIXED_USER_HOME")
        }
        let home = URL(fileURLWithPath: path, isDirectory: true).resolvingSymlinksInPath()
        guard IndexStorage.support.resolvingSymlinksInPath().path.hasPrefix(home.path + "/"),
              try fm.contentsOfDirectory(atPath: home.path).isEmpty else { fatalError("需要空白的测试目录") }

        // 两盘来自同一份目录副本，故意复用根和视频的节点标识。搜索结果仍需定位到各自的盘。
        let rootID = UUID(), clipID = UUID()
        func fixture(_ label: String, count: Int) -> Volume {
            var nodes: [Node] = []
            for i in 0..<count {
                if i.isMultiple(of: 31) { nodes.append(Node(name: "旁白-\(i)", kind: .file)) }
                nodes.append(Node(name: "归档-文稿-\(label)-\(i).txt", kind: .file, ext: "txt"))
            }
            let files = nodes.count + 4
            let media = Node(name: "归档-分组.MOV", kind: .folder, children: [
                Node(id: clipID, name: "归档-视频.MOV", kind: .file), // 旧索引未另存扩展名
                Node(name: "归档-录音.wav", kind: .file, ext: "WAV"),
                Node(name: "归档-照片.CR3", kind: .file),
                Node(name: "归档-剪辑.prproj", kind: .file, ext: "prproj"),
                Node(name: "归档-链接.mov", kind: .symlink, ext: "mov")
            ])
            nodes.append(Node(name: "原片 #1", kind: .folder, children: [media]))
            let root = Node(id: rootID, name: label, kind: .folder, children: nodes)
            return Volume(name: label, path: home.appendingPathComponent("磁盘 \(label)").path,
                          scannedAt: .now, maxDepth: 4, fileCount: files, folderCount: 2, totalBytes: 0,
                          scope: .folder, customName: "索引 \(label)", root: root)
        }
        let volumes = [fixture("A", count: 800), fixture("B", count: 803)]
        try fm.createDirectory(at: IndexStorage.support, withIntermediateDirectories: true)
        try JSONEncoder().encode(LibraryFile(volumes: volumes)).write(to: IndexStorage.legacyURL)
        for legacy in [true, false] {
            let lib = LibraryStore(readOnly: legacy)
            precondition(lib.volumes.map(\.id) == volumes.map(\.id) && lib.errorMessage == nil)
            precondition(lib.volumes.allSatisfy { ($0.root.snapshot == nil) == legacy })
            try await check(lib, volumes)
            print("PASS \(legacy ? "JSON" : "SQLite") search pages, filters, cached return, stale requests and cross-volume identity")
        }
    }

    @MainActor private static func check(_ lib: LibraryStore, _ volumes: [Volume]) async throws {
        let a = volumes[0], b = volumes[1]
        lib.searchScopeOverride = .all
        func page(_ number: Int, more: Bool) async -> [LibraryStore.SearchHit] {
            precondition(lib.searchPageNumber == number)
            guard let hits = await lib.searchInteractively(lib.currentSearchRequest, debounce: false)
                else { fatalError(lib.searchFailure ?? "当前搜索未返回结果") }
            precondition(lib.hasNextSearchPage == more && lib.searchFailure == nil)
            return hits
        }

        // 首盘正好 800 条，下一条只能从第二盘取得。完整遍历后不可重复取最后一页。
        lib.searchText = "归档-文稿"
        let docs = volumes.flatMap { $0.root.children! }.filter { $0.name.hasPrefix("归档-文稿") }
        let first = await page(1, more: true)
        precondition(first.count == 800 && first.allSatisfy { $0.volumeID == a.id })
        lib.nextSearchPage()
        let second = await page(2, more: true)
        precondition(second.count == 800 && second.allSatisfy { $0.volumeID == b.id })
        lib.nextSearchPage()
        let third = await page(3, more: false)
        precondition(third.count == 3 && (first + second + third).map(\.id) == docs.map(\.id))
        let table = lib.currentExportTable(recursive: false)
        precondition(table.name.contains("第3页") && table.columns.last?.title == "完整路径")
        precondition(table.rows.map { $0.last!.plainText } == third.map(\.fullPath))
        lib.nextSearchPage()
        precondition(lib.searchPageNumber == 3)
        lib.previousSearchPage()
        let again = lib.search(lib.searchText)
        precondition(again.map(\.resultID) == second.map(\.resultID) && lib.hasNextSearchPage)
        lib.previousSearchPage()
        lib.previousSearchPage()
        precondition(lib.searchPageNumber == 1 && lib.search(lib.searchText).map(\.id) == first.map(\.id))
        lib.nextSearchPage()
        let stale = lib.currentSearchRequest
        lib.searchText = "归档-文稿-A"
        let rejected = await lib.searchInteractively(stale, debounce: false)
        precondition(rejected == nil)
        let exact = await page(1, more: false)
        precondition(exact.count == 800)

        // 第二页同时含两盘内容，中文单字与连续翻页不能按匹配条数误当作数据库行号。
        lib.searchText = "归"
        let mixedFirst = await page(1, more: true)
        lib.nextSearchPage()
        let mixed = await page(2, more: true)
        precondition(mixedFirst.count == 800 && mixed.count == 800)
        precondition(mixed.prefix(6).allSatisfy { $0.volumeID == a.id } && mixed[6].volumeID == b.id)
        lib.refreshToken += 1
        precondition(lib.searchPageNumber == 1 && !lib.hasNextSearchPage)
        lib.searchKind = .document
        let documents = lib.search(lib.searchText)
        precondition(documents.map(\.id) == first.map(\.id) && lib.hasNextSearchPage)
        lib.nextSearchPage()
        lib.searchScopeOverride = .current
        let scoped = await page(1, more: false)
        precondition(scoped.map(\.id) == first.map(\.id))
        lib.searchScopeOverride = .all
        _ = await page(1, more: true)
        lib.nextSearchPage()
        lib.searchKind = .folder
        let folders = await page(1, more: false)
        precondition(folders.count == 2 && folders.allSatisfy { $0.node.isFolder })
        lib.searchKind = .file
        _ = await page(1, more: true)
        lib.nextSearchPage()
        let files = await page(2, more: true)
        precondition(files.allSatisfy { $0.node.kind == .file } && files[4].volumeID == b.id)
        for (kind, name) in [(SearchKind.audio, "归档-录音.wav"), (.image, "归档-照片.CR3"), (.project, "归档-剪辑.prproj")] {
            lib.searchKind = kind
            let results = await page(1, more: false)
            precondition(results.map(\.volumeID) == [a.id, b.id] && results.allSatisfy { $0.node.name == name })
        }

        lib.searchKind = .video
        let clips = await page(1, more: false)
        precondition(clips.count == 2 && clips[0].id == clips[1].id && clips[0].resultID != clips[1].resultID)
        precondition(clips[1].fullPath == b.path + "/原片 #1/归档-分组.MOV/归档-视频.MOV")
        precondition(clips[1].displayPath == "索引 B › 原片 #1 › 归档-分组.MOV")
        lib.jump(to: clips[1])
        precondition(lib.selectedVolumeID == b.id && lib.selectedNode === clips[1].node)
        precondition(lib.path.last === clips[1].node.parent && lib.path.count == 2)
        precondition(lib.searchText.isEmpty && lib.searchKind == .all && lib.searchPageNumber == 1)
        precondition(lib.canReturnToSearch)
        lib.goUp() // ⌘↑ 仍然走目录，不消耗返回搜索的位置。
        precondition(lib.path.count == 1 && lib.canGoForward && lib.canReturnToSearch)
        lib.goBack()
        precondition(lib.selectedVolumeID == a.id && lib.searchScopeOverride == .all && lib.searchKind == .video)
        precondition(lib.takeRestoredSearchResult(for: lib.currentSearchRequest) == clips[1].resultID)
        precondition(!lib.canReturnToSearch && !lib.canGoForward)

        // 浏览页已有前进历史时，翻页、打开跨盘结果再返回都不能改变原选区和目录。
        lib.searchText = ""
        let media = clips[0].ancestors.last!
        lib.openVolume(lib.volumes[0], at: media)
        lib.goUp()
        let origin = lib.currentFolder!
        precondition(lib.path.count == 1 && lib.canGoForward && lib.selectedNode === media)
        lib.searchText = "归档-文稿"
        lib.searchScopeOverride = .all
        let earlier = await page(1, more: true)
        lib.nextSearchPage()
        let later = await page(2, more: true)
        lib.jump(to: earlier[12]) // 翻页后不得打开旧页迟到的点击事件。
        precondition(lib.currentFolder === origin && lib.canGoForward && lib.searchPageNumber == 2)
        for index in [0, 799] {
            lib.jump(to: later[index])
            precondition(lib.selectedNode === later[index].node && lib.canReturnToSearch)
            lib.goBack()
            precondition(lib.searchPageNumber == 2 && lib.currentFolder === origin && lib.canGoForward)
            precondition(lib.selectedNode === media && lib.takeRestoredSearchResult(for:lib.currentSearchRequest) == later[index].resultID)
        }
        lib.previousSearchPage()
        _ = await page(1, more: true)
        lib.searchText = ""
        lib.goForward()
        precondition(lib.currentFolder === media && !lib.canGoForward)

        // 从硬盘池第 2 页跳到另一块盘根目录的文件，后退必须有效，不能从头再查。
        lib.showPool()
        lib.searchText = " 归档-文稿 "
        lib.searchKind = .document
        _ = await page(1, more: true)
        let firstRequest = lib.currentSearchRequest
        lib.nextSearchPage()
        let results = await page(2, more: true)
        let request = lib.currentSearchRequest
        let target = results[785]
        lib.jump(to: target)
        precondition(lib.screen == .browser && lib.selectedVolumeID == b.id && lib.path.isEmpty)
        precondition(lib.canGoBack && lib.canReturnToSearch && lib.searchText.isEmpty)
        lib.goBack()
        precondition(lib.screen == .pool && lib.selectedVolumeID == a.id && !lib.inspectorVisible)
        precondition(lib.searchText == " 归档-文稿 " && lib.searchScopeOverride == nil && lib.searchScope == .all)
        precondition(lib.currentSearchRequest == request && lib.hasNextSearchPage && !lib.canReturnToSearch)
        precondition(lib.cachedHits(for: request)?[785].node === target.node)
        precondition(lib.takeRestoredSearchResult(for: firstRequest) == nil)
        precondition(lib.takeRestoredSearchResult(for: request) == target.resultID)
        precondition(lib.takeRestoredSearchResult(for: request) == nil)
        let restored = await page(2, more: true)
        precondition(restored[785].node === target.node)
        lib.nextSearchPage()
        let end = await page(3, more: false)
        precondition(end.map(\.resultID) == third.map(\.resultID))
        lib.previousSearchPage()
        let previous = await page(2, more: true)
        precondition(previous.map(\.resultID) == results.map(\.resultID))
        lib.jump(to: previous[785])
        lib.selectVolume(a.id)
        precondition(!lib.canReturnToSearch)

        // 盘内搜索、换词、普通目录后退、显式回到硬盘池和索引更新。
        lib.searchText = "归档-视频"
        let local = await page(1, more: false)
        precondition(local.count == 1 && local[0].volumeID == a.id)
        lib.jump(to: local[0])
        lib.goBack()
        precondition(lib.screen == .browser && lib.searchScope == .current && lib.searchText == "归档-视频")
        lib.jump(to: local[0])
        lib.searchText = "照片"
        precondition(!lib.canReturnToSearch)
        lib.searchText = ""
        lib.goBack()
        precondition(lib.path.count == 1 && lib.canGoForward && lib.searchText.isEmpty)
        lib.searchText = "归档-视频"
        let current = await page(1, more: false)
        lib.jump(to: current[0])
        lib.showPool()
        precondition(!lib.canReturnToSearch)
        lib.searchText = "归档-视频"
        let all = await page(1, more: false)
        lib.jump(to: all[1])
        precondition(lib.canReturnToSearch)
        lib.refreshToken += 1
        precondition(!lib.canReturnToSearch)
    }
}
