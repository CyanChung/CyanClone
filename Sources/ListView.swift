import SwiftUI
import AppKit

// MARK: - 列表视图（Finder 列表的等价物）

struct FinderListView: View {
    @EnvironmentObject var lib: LibraryStore

    @State private var expanded: [Node.ID: Node] = [:]
    @State private var frames: ItemFramesKey.Value = [:]
    @State private var marqueeRect: CGRect?
    @State private var rowCache = RowCache()
    @FocusState private var focused: Bool

    private struct Row: Identifiable {
        let node: Node
        let depth: Int
        let index: Int
        var id: Node.ID { node.id }
    }

    /// 展开目录只分割被展开行所在的区间。每段仍引用分页集合，不铺平全部文件。
    private struct Rows: RandomAccessCollection {
        private struct Segment {
            let folder: Node
            let children: BrowserNodes
            let local: Range<Int>
            let start: Int
            let depth: Int
        }
        private var segments: [Segment] = []
        private(set) var endIndex = 0
        var startIndex: Int { 0 }

        mutating func append(_ children: BrowserNodes, of folder: Node, range: Range<Int>, depth: Int) {
            guard !range.isEmpty else { return }
            segments.append(Segment(folder: folder, children: children, local: range, start: endIndex, depth: depth))
            endIndex += range.count
        }

        subscript(index: Int) -> Row {
            var lower = 0, upper = segments.count
            while lower + 1 < upper {
                let mid = (lower + upper) / 2
                if segments[mid].start <= index { lower = mid } else { upper = mid }
            }
            let segment = segments[lower]
            let offset = segment.local.lowerBound + (index - segment.start)
            return Row(node: segment.children[offset], depth: segment.depth, index: index)
        }

        var directChildren: BrowserNodes? { segments.count == 1 ? segments[0].children : nil }

        func index(of node: Node) -> Int? {
            guard let parent = node.parent,
                  let segment = segments.first(where: { $0.folder === parent }),
                  let offset = segment.children.index(of: node),
                  let part = segments.first(where: { $0.folder === parent && $0.local.contains(offset) }) else { return nil }
            return part.start + offset - part.local.lowerBound
        }
    }

    private struct RowKey: Equatable {
        let folder: ObjectIdentifier?
        let revision: LibraryStore.DirectoryRevision
        let expanded: Set<Node.ID>
    }

    private final class RowCache {
        private var key: RowKey?
        private var rows = Rows()
        var lastSelectedRow: Row?

        func resolve(_ key: RowKey, build: () -> Rows) -> Rows {
            if self.key != key {
                rows = build()
                self.key = key
            }
            return rows
        }
    }

    private func makeRows(for folder: Node?) -> Rows {
        guard let folder else { return Rows() }
        let byParent = Dictionary(grouping: expanded.values, by: { $0.parent?.id })
        var rows = Rows()
        func walk(_ parent: Node, depth: Int) {
            let children = lib.browserChildren(of: parent)
            let offsets = (byParent[parent.id] ?? []).compactMap { children.index(of: $0) }.sorted()
            var start = 0
            for offset in offsets {
                rows.append(children, of: parent, range: start..<(offset + 1), depth: depth)
                walk(children[offset], depth: depth + 1)
                start = offset + 1
            }
            rows.append(children, of: parent, range: start..<children.endIndex, depth: depth)
        }
        walk(folder, depth: 0)
        return rows
    }

    var body: some View {
        let folder = lib.currentFolder
        let folderIdentity = folder.map(ObjectIdentifier.init)
        let key = RowKey(folder: folderIdentity, revision: lib.directoryRevision, expanded: Set(expanded.keys))
        let items = rowCache.resolve(key) { makeRows(for: folder) }
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                header
                Divider()

                if items.isEmpty {
                    emptyPlaceholder
                } else {
                    GeometryReader { geo in
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                ForEach(items.indices, id: \.self) { index in
                                    rowView(items[index], all: items)
                                }
                            }
                            .padding(.bottom, 12)
                            // 撑满可视高度，让目录的空白处也可以开始框选。
                            .frame(maxWidth: .infinity, minHeight: geo.size.height, alignment: .top)
                            .contentShape(Rectangle())
                            .marqueeSelect(frames: frames, rect: $marqueeRect,
                                           selection: lib.selectedNodes) { lib.replaceSelection($0) }
                            .onPreferenceChange(ItemFramesKey.self) { frames = $0 }
                        }
                        .background(
                            Color.clear
                                .contentShape(Rectangle())
                                .onTapGesture { lib.clearSelection() }
                        )
                    }
                }
            }
            .focusable()
            .focused($focused)
            .focusEffectDisabled()
            .onAppear {
                focused = true
                if let selected = visibleSelection(in: folder), let index = items.index(of: selected) {
                    proxy.scrollTo(index)
                }
            }
            .onChange(of: folderIdentity) { _, _ in
                expanded.removeAll()
                rowCache.lastSelectedRow = nil
                focused = true
                if let selected = visibleSelection(in: folder), let index = items.index(of: selected) {
                    proxy.scrollTo(index)
                } else if !items.isEmpty {
                    proxy.scrollTo(items.startIndex, anchor: .top)
                }
            }
            .onChange(of: lib.selectedVolumeID) { _, _ in expanded.removeAll() }
            .onKeyPress(.downArrow) { move(1, in: items, proxy: proxy) }
            .onKeyPress(.upArrow) { move(-1, in: items, proxy: proxy) }
            .onKeyPress(.rightArrow) {
                guard let node = lib.selectedNode else { return .ignored }
                if node.isFolder, node.childCount > 0 { expanded[node.id] = node }
                return .handled
            }
            .onKeyPress(.leftArrow) {
                guard let node = lib.selectedNode else { return .ignored }
                if node.isFolder, expanded[node.id] != nil { expanded[node.id] = nil }
                else { lib.goUp() }
                return .handled
            }
            .onKeyPress(.return) { openSelected(); return .handled }
        }
    }

    // MARK: 表头

    private var header: some View {
        HStack(spacing: 0) {
            sortHeader(.name, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 10)
            sortHeader(.date, alignment: .leading)
                .frame(width: 150, alignment: .leading)
            sortHeader(.size, alignment: .trailing)
                .frame(width: 96, alignment: .trailing)
                .padding(.trailing, 10)
            sortHeader(.kind, alignment: .leading)
                .frame(width: 128, alignment: .leading)
                .padding(.trailing, 6)
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(.secondary)
        .frame(height: 24)
        .background(Color.primary.opacity(0.045))
    }

    private func sortHeader(_ key: SortKey, alignment: HorizontalAlignment) -> some View {
        HStack(spacing: 3) {
            if lib.sortKey == key {
                Image(systemName: lib.sortAscending ? "chevron.up" : "chevron.down")
                    .font(.system(size: 7, weight: .bold))
            }
            Text(key.title)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: alignment == .trailing ? .trailing : .leading)
        .contentShape(Rectangle())
        .onTapGesture { lib.setSort(key) }
    }

    // MARK: 行

    private func rowView(_ row: Row, all: Rows) -> some View {
        HoverableListRow { hovered in
            rowContent(row, all: all, isHovered: hovered).id(row.id)
        }
    }

    private func rowContent(_ row: Row, all: Rows, isHovered: Bool) -> some View {
        let node = row.node
        let isSelected = lib.isSelected(node.id)
        let canExpand = node.isFolder && node.childCount > 0
        let isExpanded = expanded[node.id] != nil

        return HStack(spacing: 0) {
            Color.clear.frame(width: CGFloat(row.depth) * 15 + 6)

            ZStack {
                if canExpand {
                    Button {
                        expanded[node.id] = isExpanded ? nil : node
                    } label: {
                        DisclosureTriangle(expanded: isExpanded,
                                           color: isSelected ? .white.opacity(0.9) : .secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(width: 14, height: 16)

            Image(nsImage: IconProvider.shared.icon(for: node))
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 16, height: 16)
                .padding(.leading, 2)

            Text(node.name)
                .font(.system(size: 13))
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.leading, 6)
                .foregroundStyle(isSelected ? Color.white : Color.primary)

            Spacer(minLength: 8)

            Text(Fmt.date(node))
                .font(.system(size: 11.5))
                .foregroundStyle(isSelected ? Color.white.opacity(0.85) : Color.secondary)
                .monospacedDigit()
                .lineLimit(1)
                .frame(width: 150, alignment: .leading)

            Text(lib.sizeString(for: node))
                .font(.system(size: 11.5))
                .foregroundStyle(isSelected ? Color.white.opacity(0.85) : Color.secondary)
                .monospacedDigit()
                .lineLimit(1)
                .frame(width: 96, alignment: .trailing)
                .padding(.trailing, 10)

            Text(node.kindName)
                .font(.system(size: 11.5))
                .foregroundStyle(isSelected ? Color.white.opacity(0.85) : Color.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(width: 128, alignment: .leading)
                .padding(.trailing, 6)
        }
        .frame(height: 24)
        .background {
            ZStack {
                if isSelected {
                    BrowserRowSelection(at: row.index, in: all, isSelected: lib.isSelected)
                } else if isHovered {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Color.primary.opacity(0.055))
                        .padding(.horizontal, 4)
                } else if row.index % 2 == 1 {
                    Color.primary.opacity(0.022)
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { open(node) }
        .simultaneousGesture(TapGesture(count: 1).onEnded {
            let flags = NSEvent.browserSelectionModifiers
            let range = flags.contains(.shift)
            if let direct = all.directChildren {
                lib.pick(node, in: direct, additive: flags.contains(.command), range: range)
            } else {
                lib.pick(node, in: all.lazy.map(\.node), additive: flags.contains(.command), range: range)
            }
            rowCache.lastSelectedRow = row
            if !lib.columnChain.isEmpty { lib.columnChain = [] }
            focused = true
        })
        .trackFrame(node, order: row.index)
        .contextMenu { contextMenu(for: node) }
        .help(node.truncated && node.isFolder ? "已到达索引深度，未继续展开" : node.name)
    }

    private var emptyPlaceholder: some View {
        VStack(spacing: 13) {
            Image(systemName: "folder")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.tertiary)
            Text(lib.currentFolder?.truncated == true ? "索引到这一层为止" : "此文件夹是空的")
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
            if lib.currentFolder?.truncated == true {
                Text("索引记录到第 \(lib.selectedVolume?.maxDepth ?? lib.defaultDepth) 级，更深的层级不会被保存。")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: 交互

    private func open(_ node: Node) {
        if node.isFolder {
            lib.enter(node)
        } else {
            lib.revealInFinder(node)
        }
    }

    private func openSelected() {
        guard let node = lib.selectedNode else { return }
        open(node)
    }

    private func visibleSelection(in folder: Node?) -> Node? {
        guard let folder, let selected = lib.selectedNode, selected.parent === folder,
              lib.showHidden || !selected.isHiddenName else { return nil }
        return selected
    }

    private func move(_ delta: Int, in items: Rows, proxy: ScrollViewProxy) -> KeyPress.Result {
        guard !items.isEmpty else { return .ignored }
        let current = lib.selectedNodeID
        let index: Int?
        if let lastSelectedRow = rowCache.lastSelectedRow, lastSelectedRow.id == current,
           items.indices.contains(lastSelectedRow.index), items[lastSelectedRow.index].id == current {
            index = lastSelectedRow.index
        } else {
            index = lib.selectedNode.flatMap { items.index(of: $0) }
        }
        let next = index.map { min(max($0 + delta, 0), items.endIndex - 1) } ?? items.startIndex
        let row = items[next]
        if row.id != current || lib.hasMultiSelection { lib.selectOnly(row.node) }
        rowCache.lastSelectedRow = row
        proxy.scrollTo(row.index)
        return .handled
    }

    @ViewBuilder
    private func contextMenu(for node: Node) -> some View {
        if node.isFolder {
            Button("打开") { lib.enter(node) }
        } else {
            Button("在 Finder 中显示") { lib.revealInFinder(node) }
        }
        Button("复制名称") { lib.copyName(node) }
        Button("复制路径") { lib.copyPath(node) }
        Divider()
        Button("显示简介") {
            lib.selectOnly(node)
            lib.inspectorVisible = true
        }
    }
}

/// 悬停状态只刷新单行，不让鼠标移动时重算整张列表。
private struct HoverableListRow<Content: View>: View {
    @State private var hovered = false
    @ViewBuilder let content: (Bool) -> Content

    var body: some View {
        content(hovered).onHover { hovered = $0 }
    }
}
