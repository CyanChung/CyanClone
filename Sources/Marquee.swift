import SwiftUI
import AppKit

// MARK: - 框选（像 Finder 那样拖出橡皮筋多选）

/// 收集每个条目在 `Marquee.space` 坐标系里的位置，供命中判断
struct ItemFramesKey: PreferenceKey {
    static var defaultValue: [Node.ID: CGRect] = [:]
    static func reduce(value: inout [Node.ID: CGRect], nextValue: () -> [Node.ID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

enum Marquee {
    static let space = "cyanclone.marquee"
}

extension View {
    /// 上报这个条目的位置（给框选用）
    func trackFrame(_ id: Node.ID) -> some View {
        background(
            GeometryReader { g in
                Color.clear.preference(key: ItemFramesKey.self,
                                       value: [id: g.frame(in: .named(Marquee.space))])
            }
        )
    }

    /// 在容器上加橡皮筋框选：拖动拉出选框，命中的条目被选中
    func marqueeSelect(ordered: [Node],
                       frames: [Node.ID: CGRect],
                       rect: Binding<CGRect?>,
                       selection: [Node],
                       onSelect: @escaping ([Node]) -> Void) -> some View {
        modifier(MarqueeModifier(ordered: ordered,
                                 frames: frames,
                                 rect: rect,
                                 selection: selection,
                                 onSelect: onSelect))
    }
}

private struct MarqueeModifier: ViewModifier {
    let ordered: [Node]
    let frames: [Node.ID: CGRect]
    @Binding var rect: CGRect?
    let selection: [Node]
    let onSelect: ([Node]) -> Void

    /// 拖动开始时的选区快照（⌘ 加选时用，避免一路累积）
    @State private var base: [Node]?
    @State private var additive = false

    func body(content: Content) -> some View {
        content
            .coordinateSpace(name: Marquee.space)
            .simultaneousGesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .named(Marquee.space))
                    .onChanged { value in
                        if base == nil {
                            base = selection
                            additive = NSEvent.modifierFlags.contains(.command)
                        }
                        let r = CGRect(x: min(value.startLocation.x, value.location.x),
                                       y: min(value.startLocation.y, value.location.y),
                                       width: abs(value.location.x - value.startLocation.x),
                                       height: abs(value.location.y - value.startLocation.y))
                        rect = r

                        let hits = ordered.filter { frames[$0.id]?.intersects(r) ?? false }
                        if additive, let base {
                            var merged = base
                            for h in hits where !merged.contains(where: { $0.id == h.id }) {
                                merged.append(h)
                            }
                            onSelect(merged)
                        } else {
                            onSelect(hits)
                        }
                    }
                    .onEnded { _ in
                        rect = nil
                        base = nil
                    }
            )
            .overlay(alignment: .topLeading) {
                if let r = rect, r.width > 0, r.height > 0 {
                    Rectangle()
                        .fill(Color.accentColor.opacity(0.13))
                        .overlay(
                            Rectangle().stroke(Color.accentColor.opacity(0.5), lineWidth: 1)
                        )
                        .frame(width: r.width, height: r.height)
                        .offset(x: r.minX, y: r.minY)
                        .allowsHitTesting(false)
                }
            }
    }
}
