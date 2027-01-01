import SwiftUI
import AppKit

private struct BrowserRowLocation: Equatable {
    let folder: ObjectIdentifier
    let nodeID: Node.ID
    let index: Int

    static func index(of selected: Node?, in items: BrowserNodes, folder: Node,
                      previous: BrowserRowLocation?) -> Int? {
        guard let selected else { return nil }
        if let previous, previous.folder == ObjectIdentifier(folder), previous.nodeID == selected.id,
           items.indices.contains(previous.index), items[previous.index] === selected {
            return previous.index
        }
        return items.index(of: selected)
    }
}

// MARK: - 分栏视图（Finder 的分栏浏览）

struct FinderColumnView: View {
    @EnvironmentObject var lib: LibraryStore
    @FocusState private var focused: Bool

    /// 用户手动拖动后的列宽（列 index -> 宽度）；没拖过就用自适应宽度
    @State private var manualWidths: [Int: CGFloat] = [:]
    @State private var measuredWidths: [WidthKey: WidthEntry] = [:]
    @State private var keyboardLocation: BrowserRowLocation?

    private struct WidthKey: Hashable {
        let folder: ObjectIdentifier
        let showHidden: Bool
    }

    private struct WidthEntry {
        weak var folder: Node?
        let width: CGFloat
    }

    /// 每列选中的那一项；只影响列的展开，不改变"当前位置"
    private var chain: [Node] { lib.columnChain }

    private var columnFolders: [Node] {
        guard let base = lib.currentFolder else { return [] }
        return [base] + chain.filter(\.isFolder)
    }

    var body: some View {
        let folders = columnFolders
        let identities = folders.map(ObjectIdentifier.init)
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: true) {
                HStack(spacing: 0) {
                    ForEach(Array(folders.enumerated()), id: \.offset) { index, folder in
                        let items = lib.browserChildren(of: folder)
                        let key = WidthKey(folder: identities[index], showHidden: lib.showHidden)
                        let cached = measuredWidths[key]
                        let width = manualWidths[index] ?? (cached?.folder === folder ? cached?.width : nil) ?? 220
                        let taskKey = manualWidths[index] == nil ? key : nil
                        column(items: items, index: index, folders: folders, identity: identities[index], width: width)
                            .id(identities[index])
                            .task(id: taskKey, priority: .utility) {
                                guard let taskKey else { return }
                                await measureWidth(for: folder, key: taskKey, items: items)
                            }
                        ColumnResizer(
                            currentWidth: width,
                            onWidthChange: { manualWidths[index] = $0 }
                        )
                        .zIndex(1)
                    }
                }
            }
            .onChange(of: identities) { previous, current in
                // 列数变了，丢掉越界的手动宽度，避免错位
                if current.count < previous.count {
                    manualWidths = manualWidths.filter { $0.key < current.count }
                }
                // 在已有分栏中起拖时会收起右侧旧目录，避免把起拖的栏再次横向滚动。
                guard !current.isEmpty, !previous.starts(with: current) else { return }
                if current.first == previous.first {
                    withAnimation(.easeOut(duration: 0.18)) {
                        proxy.scrollTo(current[current.count - 1], anchor: .trailing)
                    }
                } else {
                    proxy.scrollTo(current[0], anchor: .leading)
                }
            }
        }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onAppear { focused = true }
        .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow], phases: [.down, .repeat]) { press in
            guard press.modifiers.isDisjoint(with: [.command, .option, .control, .shift]) else { return .ignored }
            return move(in: folders, with: press.key)
        }
        .onKeyPress(.return) {
            guard let node = lib.selectedNode else { return .ignored }
            open(node)
            return .handled
        }
    }

    private func requiredWidth(_ node: Node) -> CGFloat {
        let font = NSFont.systemFont(ofSize: 12.5)
        let width = (node.name as NSString).size(withAttributes: [.font: font]).width
        return min(560, width + (node.isFolder && node.childCount > 0 ? 52 : 38))
    }

    /// 大目录先测首屏附近的名称，后续行滚入时再扩宽，避免仅为测宽读取全部页。
    @MainActor
    private func measureWidth(for folder: Node, key: WidthKey, items: BrowserNodes) async {
        guard measuredWidths[key]?.folder !== folder else { return }
        let clock = ContinuousClock()
        var deadline = clock.now.advanced(by: .milliseconds(5))
        var widest: CGFloat = 180
        for (index, node) in items.prefix(items.isPaged ? 256 : items.count).enumerated() {
            widest = max(widest, requiredWidth(node))
            if widest >= 560 { break }
            if index.isMultiple(of: 16), clock.now >= deadline {
                do { try await Task.sleep(for: .milliseconds(2)) } catch { return }
                deadline = clock.now.advanced(by: .milliseconds(5))
            }
        }
        guard !Task.isCancelled else { return }
        if measuredWidths.count >= 32 {
            let activeFolders = Set(columnFolders.map(ObjectIdentifier.init))
            measuredWidths = measuredWidths.filter { activeFolders.contains($0.key.folder) && $0.value.folder != nil }
        }
        if let cached = measuredWidths[key], cached.folder === folder { widest = max(widest, cached.width) }
        measuredWidths[key] = WidthEntry(folder: folder, width: widest)
    }

    private func column(items: BrowserNodes, index: Int, folders: [Node], identity: ObjectIdentifier,
                        width: CGFloat) -> some View {
        ScrollViewReader { proxy in
            // 让懒加载容器只包含等高行，避免大幅滚动后按首尾占位行估错内容高度。
            LazyVStack(spacing: 0) {
                // 用显示位置作滚动目标，避免 SwiftUI 为收集节点 ID 解码整个目录。
                ForEach(items.indices, id: \.self) { order in
                    let node = items[order]
                    columnRow(node, order: order, index: index, folders: folders, items: items)
                        .onAppear {
                            guard items.isPaged, manualWidths[index] == nil else { return }
                            let key = WidthKey(folder: identity, showHidden: lib.showHidden)
                            let cached = measuredWidths[key]
                            let current = cached?.folder === folders[index] ? cached?.width ?? width : width
                            guard current < 560 else { return }
                            let needed = requiredWidth(node)
                            if needed > current {
                                measuredWidths[key] = WidthEntry(folder: folders[index], width: needed)
                            }
                        }
                }
            }
            .padding(.top, ColumnMarquee.top)
            .padding(.bottom, ColumnMarquee.bottom)
            .modifier(ColumnDragSelection(items: items, folder: folders[index], proxy: proxy) {
                focused = true
                keyboardLocation = nil
                if lib.columnChain.count > index {
                    lib.columnChain = Array(folders.dropFirst().prefix(index))
                }
            })
            .onAppear {
                if let selected = lib.selectedNode, selected.parent === folders[index],
                   let order = items.index(of: selected) { proxy.scrollTo(order) }
            }
            .onChange(of: keyboardLocation) { _, location in
                guard let location, location.folder == identity else { return }
                proxy.scrollTo(location.index)
            }
        }
        .frame(width: width)
    }

    private func columnRow(_ node: Node, order: Int, index: Int, folders: [Node], items: BrowserNodes) -> some View {
        let isSelected = lib.isSelected(node.id)
        return HStack(spacing: 6) {
            Image(nsImage: IconProvider.shared.icon(for: node))
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 16, height: 16)
            Text(node.name)
                .font(.system(size: 12.5))
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(isSelected ? Color.white : Color.primary)
            Spacer(minLength: 4)
            if node.isFolder && node.childCount > 0 {
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(isSelected ? Color.white.opacity(0.7) : Color.secondary.opacity(0.6))
            }
        }
        .padding(.horizontal, 8)
        .frame(height: ColumnMarquee.rowHeight)
        .background {
            if isSelected {
                BrowserRowSelection(at: order, in: items, isSelected: lib.isSelected)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            focused = true
            let flags = NSEvent.browserSelectionModifiers
            if flags.contains(.command) || flags.contains(.shift) {
                lib.pick(node, in: items, additive: flags.contains(.command), range: flags.contains(.shift))
            } else {
                select(node, at: index, in: folders)
            }
        }
        .contextMenu {
            Button(node.isFolder ? "打开" : "在 Finder 中显示") { open(node) }
            Button("复制名称") { lib.copyName(node) }
            Button("复制路径") { lib.copyPath(node) }
        }
        .help(node.name)
        .id(node.id)
    }

    private func select(_ node: Node, at index: Int, in folders: [Node]) {
        lib.columnChain = Array(folders.dropFirst().prefix(index)) + [node]
        lib.selectOnly(node)
    }

    private func open(_ node: Node) {
        if node.isFolder { lib.go(to: node.chainToRoot()) }
        else { lib.revealInFinder(node) }
    }

    private func move(in folders: [Node], with key: KeyEquivalent) -> KeyPress.Result {
        guard !folders.isEmpty else { return .ignored }
        let selected = lib.selectedNode
        let index = folders.firstIndex { $0 === selected?.parent } ?? 0
        let folder = folders[index]
        switch key {
        case .leftArrow:
            guard index > 0 else {
                guard lib.canGoBack else { return .ignored }
                lib.goUp()
                return .handled
            }
            select(folder, at: index - 1, in: folders)
            let parent = folders[index - 1]
            if let offset = lib.browserChildren(of: parent).index(of: folder) {
                keyboardLocation = .init(folder: ObjectIdentifier(parent), nodeID: folder.id, index: offset)
            }
        case .rightArrow:
            guard let selected, selected.isFolder, let child = lib.browserChildren(of: selected).first else {
                return .ignored
            }
            select(child, at: index + 1, in: Array(folders.prefix(index + 1)) + [selected])
            keyboardLocation = .init(folder: ObjectIdentifier(selected), nodeID: child.id, index: 0)
        default:
            let items = lib.browserChildren(of: folder)
            guard !items.isEmpty else { return .ignored }
            let delta = key == .upArrow ? -1 : 1
            let current = BrowserRowLocation.index(of: selected, in: items, folder: folder, previous: keyboardLocation)
            let next = current.map { min(max($0 + delta, 0), items.count - 1) } ?? 0
            let node = items[next]
            select(node, at: index, in: folders)
            keyboardLocation = .init(folder: ObjectIdentifier(folder), nodeID: node.id, index: next)
        }
        return .handled
    }
}

/// 列与列之间可拖动的分隔条：拖动改变左侧那一列的宽度（像 Finder 拉列宽）
private struct ColumnResizer: View {
    let currentWidth: CGFloat
    let onWidthChange: (CGFloat) -> Void

    @State private var startWidth: CGFloat? = nil
    @State private var hovering = false

    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(hovering ? 0.18 : 0.08))
            .frame(width: 1)
            .overlay {
                // 1px 的线，但给 12px 宽的可抓区域，好拖
                Color.clear
                    .frame(width: 12)
                    .contentShape(Rectangle())
                    .onHover { inside in
                        hovering = inside
                        if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { g in
                                let base = startWidth ?? currentWidth
                                if startWidth == nil { startWidth = base }
                                onWidthChange(min(max(base + g.translation.width, 140), 760))
                            }
                            .onEnded { _ in startWidth = nil }
                    )
            }
    }
}

// MARK: - 图标视图

struct FinderIconView: View {
    @EnvironmentObject var lib: LibraryStore
    @FocusState private var focused: Bool

    @State private var frames: ItemFramesKey.Value = [:]
    @State private var framesFolder: ObjectIdentifier?
    @State private var marqueeRect: CGRect?
    @State private var keyboardLocation: BrowserRowLocation?

    private let minimumCellWidth: CGFloat = 108
    private let columnSpacing: CGFloat = 8
    private let gridPadding: CGFloat = 14

    var body: some View {
        let folder = lib.currentFolder
        let identity = folder.map(ObjectIdentifier.init)
        let items = folder.map { lib.browserChildren(of: $0) } ?? []
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView {
                    if items.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "folder")
                                .font(.system(size: 30, weight: .ultraLight))
                                .foregroundStyle(.quaternary)
                            Text(folder?.truncated == true ? "索引到这一层为止" : "此文件夹是空的")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 80)
                        .frame(minHeight: geo.size.height, alignment: .top)
                    } else {
                        let columns = [GridItem(.adaptive(minimum: minimumCellWidth, maximum: 160), spacing: columnSpacing)]
                        LazyVGrid(columns: columns, alignment: .leading, spacing: 6) {
                            ForEach(items.indices, id: \.self) { order in
                                let node = items[order]
                                cell(node, items: items)
                                    .id(node.id)
                                    .trackFrame(node, order: order)
                            }
                        }
                        .padding(gridPadding)
                        // 撑满可视高度：空白处也能拉出选框
                        .frame(maxWidth: .infinity, minHeight: geo.size.height, alignment: .topLeading)
                        .contentShape(Rectangle())
                        .marqueeSelect(frames: framesFolder == identity ? frames : [:], rect: $marqueeRect,
                                       selection: lib.selectedNodes) { lib.replaceSelection($0) }
                        .onPreferenceChange(ItemFramesKey.self) {
                            frames = $0
                            framesFolder = identity
                        }
                    }
                }
                .id(identity)
                .onAppear {
                    if let selected = lib.selectedNode, selected.parent === folder,
                       let order = items.index(of: selected) { proxy.scrollTo(order) }
                }
                .onChange(of: keyboardLocation) { _, location in
                    guard let location, location.folder == identity else { return }
                    proxy.scrollTo(location.index)
                }
            }
            .focusable()
            .focused($focused)
            .focusEffectDisabled()
            .onAppear { focused = true }
            .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow], phases: [.down, .repeat]) { press in
                guard let folder, press.modifiers.isDisjoint(with: [.command, .option, .control, .shift]) else {
                    return .ignored
                }
                let gridWidth = max(0, geo.size.width - 2 * gridPadding)
                let rowLength = max(1, Int((gridWidth + columnSpacing) / (minimumCellWidth + columnSpacing)))
                return move(in: folder, items: items, rowLength: rowLength, with: press.key)
            }
            .onKeyPress(.return) {
                guard let node = lib.selectedNode else { return .ignored }
                open(node)
                return .handled
            }
        }
        .onChange(of: identity) { _, _ in marqueeRect = nil }
    }

    private func cell(_ node: Node, items: BrowserNodes) -> some View {
        let isSelected = lib.isSelected(node.id)
        return VStack(spacing: 5) {
            Image(nsImage: IconProvider.shared.icon(for: node))
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 64, height: 64)
                .padding(5)
                .background {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isSelected ? Color.accentColor : Color.clear)
                }

            Text(node.name)
                .font(.system(size: 12))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .truncationMode(.middle)
                .padding(.horizontal, 3)
                .padding(.vertical, 2)
                .background {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(isSelected ? Color.accentColor : Color.clear)
                }
                .foregroundStyle(isSelected ? Color.white : Color.primary)
        }
        .frame(minWidth: 96, maxWidth: .infinity)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { open(node) }
        .simultaneousGesture(TapGesture(count: 1).onEnded {
            focused = true
            let flags = NSEvent.browserSelectionModifiers
            lib.pick(node, in: items,
                     additive: flags.contains(.command),
                     range: flags.contains(.shift))
        })
        .contextMenu {
            Button(node.isFolder ? "打开" : "在 Finder 中显示") { open(node) }
            Button("复制名称") { lib.copyName(node) }
            Button("复制路径") { lib.copyPath(node) }
        }
        .help("\(node.name)\n\(node.kindName)")
    }

    private func open(_ node: Node) {
        if node.isFolder { lib.enter(node) }
        else { lib.revealInFinder(node) }
    }

    private func move(in folder: Node, items: BrowserNodes, rowLength: Int, with key: KeyEquivalent) -> KeyPress.Result {
        guard !items.isEmpty else { return .ignored }
        let delta: Int
        switch key {
        case .leftArrow: delta = -1
        case .rightArrow: delta = 1
        case .upArrow: delta = -rowLength
        default: delta = rowLength
        }
        let current = BrowserRowLocation.index(of: lib.selectedNode, in: items, folder: folder,
                                               previous: keyboardLocation)
        let next = current.map { min(max($0 + delta, 0), items.count - 1) } ?? 0
        let node = items[next]
        lib.selectOnly(node)
        keyboardLocation = .init(folder: ObjectIdentifier(folder), nodeID: node.id, index: next)
        return .handled
    }
}
