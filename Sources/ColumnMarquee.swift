import SwiftUI
import AppKit

/// 分栏的行高固定，直接用内容坐标计算范围。滚出 LazyVStack 的行仍然参与选区。
struct ColumnMarquee {
    static let rowHeight: CGFloat = 24
    static let top: CGFloat = 4
    static let bottom: CGFloat = 8

    private let startY: CGFloat
    private let base: [Node]
    private let baseIDs: Set<Node.ID>
    private var lastRange: Range<Int>?
    private var hits: [Node] = []
    private var upward = false

    init(startY: CGFloat, keeping selection: [Node]) {
        self.startY = startY
        base = selection
        baseIDs = Set(selection.lazy.map(\.id))
    }

    func range(to y: CGFloat, count: Int) -> Range<Int> {
        let low = min(startY, y) - Self.top
        let high = max(startY, y) - Self.top
        let first = min(count, max(0, Int(floor(low / Self.rowHeight))))
        let end = min(count, max(0, Int(ceil(max(low + 0.5, high) / Self.rowHeight))))
        return first..<end
    }

    mutating func invalidateRange() { lastRange = nil }

    /// 分栏只高亮命中的行。指针仍在同一行时，无需重复发布选择。
    mutating func change<C: RandomAccessCollection>(to y: CGFloat, in items: C) -> [Node]?
        where C.Element == Node, C.Index == Int {
        let range = range(to: y, count: items.count)
        guard range != lastRange else { return nil }
        // 拖选超过页缓存容量时仍只读刚跨过的行，反向、重排后再重新命中。
        let up = y < startY
        if upward != up || (up ? lastRange?.upperBound != range.upperBound : lastRange?.lowerBound != range.lowerBound) {
            hits = []
        }
        lastRange = range
        upward = up
        let lower = items.startIndex + range.lowerBound
        let upper = items.startIndex + range.upperBound
        if hits.count > range.count {
            hits.removeLast(hits.count - range.count)
        } else if up {
            hits.append(contentsOf: items[lower..<(upper - hits.count)].reversed())
        } else {
            hits.append(contentsOf: items[(lower + hits.count)..<upper])
        }
        if base.isEmpty { return hits }
        return Marquee.appending(hits, to: base, excluding: baseIDs)
    }

    /// 接近上下边缘时，每次带入一行。已到首尾时停止。
    static func scrollTarget(pointer: CGFloat, offset: CGFloat, height: CGFloat, count: Int) -> Int? {
        guard count > 0, height > 0 else { return nil }
        let edge = min(24, height / 4)
        if pointer < edge, offset > top + 0.5 {
            return min(count - 1, Int(ceil((offset - top) / rowHeight)) - 1)
        }
        if pointer > height - edge, offset + height < top + CGFloat(count) * rowHeight - 0.5 {
            return max(0, Int(floor((offset + height - top) / rowHeight)))
        }
        return nil
    }
}

/// 每栏独立的坐标系、手势和滚动任务。普通滚动只记录偏移，不刷新视图。
struct ColumnDragSelection: ViewModifier {
    let items: BrowserNodes
    let folder: Node
    let proxy: ScrollViewProxy
    let onBegin: () -> Void
    @EnvironmentObject private var lib: LibraryStore
    @Namespace private var viewport
    @GestureState private var dragging = false
    @State private var drag: ColumnMarquee?
    @State private var pointerY: CGFloat = 0
    @State private var scroll = Offset()

    private final class Offset { var y: CGFloat = 0 }

    func body(content: Content) -> some View {
        GeometryReader { geo in
            ScrollView {
                content
                    .frame(maxWidth: .infinity, minHeight: geo.size.height, alignment: .topLeading)
                    .contentShape(Rectangle())
                    .onGeometryChange(for: CGFloat.self) { bounds in
                        -bounds.frame(in: .scrollView(axis: .vertical)).minY
                    } action: { offset in
                        scroll.y = offset
                        if drag != nil { update(pointerY, height: geo.size.height) }
                    }
                    .highPriorityGesture(selectionGesture(size: geo.size))
            }
            .coordinateSpace(name: viewport)
            .onChange(of: lib.directoryRevision) { old, new in
                guard drag != nil else { return }
                guard old.indexRevision == new.indexRevision, old.showHidden == new.showHidden else {
                    finish()
                    return
                }
                // 按大小排序时，后台测量会移动行。按新顺序重新命中，维持原来的拖动锚点。
                drag?.invalidateRange()
                update(pointerY, height: geo.size.height)
            }
            .task(id: drag != nil && nearEdge(height: geo.size.height) ? lib.directoryRevision : nil) {
                guard drag != nil, nearEdge(height: geo.size.height) else { return }
                do {
                    try await Task.sleep(for: .milliseconds(100))
                    while !Task.isCancelled, drag != nil,
                          let index = ColumnMarquee.scrollTarget(pointer: pointerY, offset: scroll.y,
                                      height: geo.size.height, count: items.count), items.indices.contains(index) {
                        let up = pointerY < geo.size.height / 2
                        proxy.scrollTo(index, anchor: up ? .top : .bottom)
                        let distance = max(0, min(pointerY, geo.size.height - pointerY))
                        try await Task.sleep(for: .milliseconds(34 + Int(distance * 3)))
                    }
                } catch { /* 手势结束或已离开滚动区 */ }
            }
        }
        .onChange(of: dragging) { _, active in if !active { finish() } }
        .onDisappear { finish() }
    }

    private func nearEdge(height: CGFloat) -> Bool {
        let edge = min(24, height / 4)
        return pointerY < edge || pointerY > height - edge
    }

    private func selectionGesture(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(viewport))
            .updating($dragging) { _, state, _ in state = true }
            .onChanged { value in
                if drag == nil {
                    // 两侧各 6pt 留给列宽分隔条。
                    guard value.startLocation.x >= 6, value.startLocation.x < size.width - 6 else { return }
                    let add = NSEvent.browserSelectionModifiers.contains(.command)
                    let base = add ? lib.selectedNodes.filter { $0.parent === folder } : []
                    drag = ColumnMarquee(startY: value.startLocation.y + scroll.y, keeping: base)
                    onBegin()
                }
                update(value.location.y, height: size.height)
            }
            .onEnded { value in
                update(value.location.y, height: size.height)
                finish()
            }
    }

    private func update(_ y: CGFloat, height: CGFloat) {
        guard drag != nil else { return }
        pointerY = y
        let contentY = min(height, max(0, y)) + scroll.y
        if let nodes = drag?.change(to: contentY, in: items) {
            lib.replaceSelection(nodes)
        }
    }

    private func finish() {
        drag = nil
    }
}
