import SwiftUI
import AppKit

extension NSEvent {
    /// 优先使用这次点击或拖动携带的修饰键，避免手势回调时按键已松开。
    @MainActor static var browserSelectionModifiers: ModifierFlags {
        guard let event = NSApp?.currentEvent else { return NSEvent.modifierFlags }
        switch event.type {
        case .leftMouseDown, .leftMouseUp, .leftMouseDragged: return event.modifierFlags
        default: return NSEvent.modifierFlags
        }
    }
}

// MARK: - 框选（像 Finder 那样拖出橡皮筋多选）

/// 收集每个条目在 `Marquee.space` 坐标系里的位置，供命中判断
struct ItemFramesKey: PreferenceKey {
    static var defaultValue: [Node.ID: Marquee.ItemFrame] = [:]
    static func reduce(value: inout [Node.ID: Marquee.ItemFrame], nextValue: () -> [Node.ID: Marquee.ItemFrame]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

enum Marquee {
    static let space = "cyanclone.marquee"

    struct ItemFrame: Equatable {
        let node: Node
        let order: Int
        let rect: CGRect

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.node === rhs.node && lhs.order == rhs.order && lhs.rect == rhs.rect
        }
    }

    static func hits(in rect: CGRect, frames: ItemFramesKey.Value) -> [Node] {
        frames.values.filter { $0.rect.intersects(rect) }
            .sorted { $0.order < $1.order }
            .map(\.node)
    }

    static func appending(_ hits: [Node], to selection: [Node], excluding ids: Set<Node.ID>) -> [Node] {
        selection + hits.filter { !ids.contains($0.id) }
    }
}

extension View {
    /// 上报这个条目的位置（给框选用）
    func trackFrame(_ node: Node, order: Int) -> some View {
        background(
            GeometryReader { g in
                Color.clear.preference(key: ItemFramesKey.self,
                                       value: [node.id: .init(node: node, order: order,
                                                              rect: g.frame(in: .named(Marquee.space)))])
            }
        )
    }

    /// 在容器上加橡皮筋框选：拖动拉出选框，命中的条目被选中
    func marqueeSelect(frames: ItemFramesKey.Value,
                       rect: Binding<CGRect?>,
                       selection: [Node],
                       onSelect: @escaping ([Node]) -> Void) -> some View {
        modifier(MarqueeModifier(frames: frames,
                                 rect: rect,
                                 selection: selection,
                                 onSelect: onSelect))
    }
}

private struct MarqueeModifier: ViewModifier {
    let frames: ItemFramesKey.Value
    @Binding var rect: CGRect?
    let selection: [Node]
    let onSelect: ([Node]) -> Void

    /// 拖动开始时的选区快照（⌘ 加选时用，避免一路累积）
    @State private var base: (nodes: [Node], ids: Set<Node.ID>)?
    @State private var lastHits: [Node.ID]?

    func body(content: Content) -> some View {
        content
            .coordinateSpace(name: Marquee.space)
            .simultaneousGesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .named(Marquee.space))
                    .onChanged { value in
                        if lastHits == nil, NSEvent.browserSelectionModifiers.contains(.command) {
                            base = (selection, Set(selection.lazy.map(\.id)))
                        }
                        let r = CGRect(x: min(value.startLocation.x, value.location.x),
                                       y: min(value.startLocation.y, value.location.y),
                                       width: abs(value.location.x - value.startLocation.x),
                                       height: abs(value.location.y - value.startLocation.y))
                        rect = r

                        let hits = Marquee.hits(in: r, frames: frames)
                        let ids = hits.map(\.id)
                        guard ids != lastHits else { return }
                        lastHits = ids
                        if let base {
                            onSelect(Marquee.appending(hits, to: base.nodes, excluding: base.ids))
                        } else {
                            onSelect(hits)
                        }
                    }
                    .onEnded { _ in
                        rect = nil
                        base = nil
                        lastHits = nil
                    }
            )
            .overlay(alignment: .topLeading) {
                if let rect, rect.width > 0, rect.height > 0 { MarqueeOutline(rect: rect) }
            }
    }
}

private struct MarqueeOutline: View {
    let rect: CGRect

    var body: some View {
        Rectangle()
            .fill(Color.accentColor.opacity(0.13))
            .overlay(Rectangle().strokeBorder(Color.accentColor.opacity(0.5), lineWidth: 1))
            .frame(width: rect.width, height: rect.height)
            .offset(x: rect.minX, y: rect.minY)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
