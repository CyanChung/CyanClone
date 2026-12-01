import SwiftUI
import AppKit

// MARK: - 分栏视图（Finder 的分栏浏览）

struct FinderColumnView: View {
    @EnvironmentObject var lib: LibraryStore

    /// 用户手动拖动后的列宽（列 index -> 宽度）；没拖过就用自适应宽度
    @State private var manualWidths: [Int: CGFloat] = [:]

    /// 每列选中的那一项；只影响列的展开，不改变"当前位置"
    private var chain: [Node] { lib.columnChain }

    private var columns: [[Node]] {
        guard let base = lib.currentFolder else { return [] }
        var cols: [[Node]] = [lib.visibleChildren(of: base)]
        for node in chain where node.isFolder {
            cols.append(lib.visibleChildren(of: node))
        }
        return cols
    }

    var body: some View {
        let cols = columns
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: true) {
                HStack(spacing: 0) {
                    ForEach(Array(cols.enumerated()), id: \.offset) { index, items in
                        column(items: items, index: index)
                            .id(index)
                        ColumnResizer(
                            currentWidth: widthFor(index: index, items: items),
                            onWidthChange: { manualWidths[index] = $0 }
                        )
                    }
                }
            }
            .onChange(of: cols.count) { _, newCount in
                // 列数变了，丢掉越界的手动宽度，避免错位
                manualWidths = manualWidths.filter { $0.key < newCount }
                guard newCount > 0 else { return }
                withAnimation(.easeOut(duration: 0.18)) {
                    proxy.scrollTo(newCount - 1, anchor: .trailing)
                }
            }
        }
    }

    private func widthFor(index: Int, items: [Node]) -> CGFloat {
        if let manual = manualWidths[index] { return manual }
        return autoWidth(items: items)
    }

    /// 像 Finder 一样，按这一列最长的名字算宽度；夹在 180–560 之间
    /// （上限放宽过：4K 素材名经常很长，420 会把名字截成省略号）
    private func autoWidth(items: [Node]) -> CGFloat {
        let font = NSFont.systemFont(ofSize: 12.5)
        let iconW: CGFloat = 16
        let gap: CGFloat = 6
        let hPad: CGFloat = 8
        let chevronW: CGFloat = 14
        var widest: CGFloat = 0
        for node in items {
            let textW = (node.name as NSString).size(withAttributes: [.font: font]).width
            var w = hPad * 2 + iconW + gap + textW
            if node.isFolder && node.childCount > 0 { w += chevronW }
            widest = max(widest, w)
        }
        return min(max(widest, 180), 560)
    }

    private func column(items: [Node], index: Int) -> some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                Color.clear.frame(height: 4)
                ForEach(items) { node in
                    let isSelected = lib.isSelected(node.id)
                    HStack(spacing: 6) {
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
                    .frame(height: 24)
                    .background {
                        if isSelected {
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(Color.accentColor)
                                .padding(.horizontal, 4)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { select(node, column: index, items: items) }
                    .contextMenu {
                        if node.isFolder {
                            Button("打开") { lib.enter(node) }
                        } else {
                            Button("在 Finder 中显示") { lib.revealInFinder(node) }
                        }
                        Button("复制名称") { lib.copyName(node) }
                        Button("复制路径") { lib.copyPath(node) }
                    }
                    .help(node.name)
                }
                Color.clear.frame(height: 8)
            }
        }
        .frame(width: widthFor(index: index, items: items))
    }

    private func select(_ node: Node, column index: Int, items: [Node]) {
        let flags = NSEvent.modifierFlags

        // ⌘ / ⇧：在当列里加选、连选，不改变列的展开状态
        if flags.contains(.command) || flags.contains(.shift) {
            lib.pick(node, in: items,
                     additive: flags.contains(.command),
                     range: flags.contains(.shift))
            return
        }

        // 只展开右侧的列，不动导航状态（和 Finder 的分栏一致）
        var newChain = Array(chain.prefix(index))
        newChain.append(node)
        lib.columnChain = newChain
        lib.selectOnly(node)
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
                        DragGesture(minimumDistance: 1)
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

    @State private var frames: [Node.ID: CGRect] = [:]
    @State private var marqueeRect: CGRect?

    private var items: [Node] {
        guard let folder = lib.currentFolder else { return [] }
        return lib.visibleChildren(of: folder)
    }

    private let columns = [GridItem(.adaptive(minimum: 108, maximum: 160), spacing: 8)]

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                let list = items
                if list.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "folder")
                            .font(.system(size: 30, weight: .ultraLight))
                            .foregroundStyle(.quaternary)
                        Text(lib.currentFolder?.truncated == true ? "索引到这一层为止" : "此文件夹是空的")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 80)
                    .frame(minHeight: geo.size.height, alignment: .top)
                } else {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 6) {
                        ForEach(list) { node in
                            cell(node)
                        }
                    }
                    .padding(14)
                    // 撑满可视高度：空白处也能拉出选框
                    .frame(maxWidth: .infinity,
                           minHeight: geo.size.height,
                           alignment: .topLeading)
                    .contentShape(Rectangle())
                    .marqueeSelect(ordered: list,
                                   frames: frames,
                                   rect: $marqueeRect,
                                   selection: lib.selectedNodes) { lib.replaceSelection($0) }
                    .onPreferenceChange(ItemFramesKey.self) { frames = $0 }
                }
            }
        }
    }

    private func cell(_ node: Node) -> some View {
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
                        .fill(isSelected && true ? Color.accentColor : Color.clear)
                }
                .foregroundStyle(isSelected ? Color.white : Color.primary)
        }
        .frame(minWidth: 96, maxWidth: .infinity)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            if node.isFolder { lib.enter(node) } else { lib.revealInFinder(node) }
        }
        .simultaneousGesture(TapGesture(count: 1).onEnded {
            let flags = NSEvent.modifierFlags
            lib.pick(node, in: items,
                     additive: flags.contains(.command),
                     range: flags.contains(.shift))
        })
        .contextMenu {
            if node.isFolder {
                Button("打开") { lib.enter(node) }
            } else {
                Button("在 Finder 中显示") { lib.revealInFinder(node) }
            }
            Button("复制名称") { lib.copyName(node) }
            Button("复制路径") { lib.copyPath(node) }
        }
        .trackFrame(node.id)
        .help("\(node.name)\n\(node.kindName)")
    }
}
