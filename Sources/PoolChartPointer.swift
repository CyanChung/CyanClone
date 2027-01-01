import SwiftUI
import AppKit

/// 图表统一用 AppKit 本地坐标命中。单击即时选中，双击沿用系统时间间隔，
/// 只有两次都落在同一项时才打开。图形本身保留 VoiceOver 操作。
struct PoolChartPointer: NSViewRepresentable {
    let events: PoolSelection
    let metric: PoolMetric
    let total: Int64
    @Binding var hover: PoolSlice.ID?
    let hit: (CGPoint) -> PoolSlice?

    func makeNSView(context: Context) -> Surface { Surface(self) }
    func updateNSView(_ view: Surface, context: Context) { view.owner = self }

    final class Surface: NSView {
        var owner: PoolChartPointer
        private var press: (id: PoolSlice.ID, point: CGPoint)?
        private var previous: PoolSlice.ID?
        override var isFlipped: Bool { true }

        init(_ owner: PoolChartPointer) {
            self.owner = owner
            super.init(frame: .zero)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .inVisibleRect,
                .mouseMoved, .mouseEnteredAndExited], owner: self))
        }

        required init?(coder: NSCoder) { nil }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? {
            // 圆心、空白区及间隙留给下层按钮或滚动视图。
            guard let view = super.hitTest(point), owner.hit(convert(point, from: superview)) != nil else { return nil }
            return view
        }

        override func mouseDown(with event: NSEvent) {
            let p = convert(event.locationInWindow, from: nil)
            press = owner.hit(p).map { ($0.id, p) }
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start = press?.point else { return }
            let p = convert(event.locationInWindow, from: nil)
            if hypot(p.x - start.x, p.y - start.y) >= 5 { press = nil; previous = nil }
        }

        override func mouseUp(with event: NSEvent) {
            defer { press = nil }
            let p = convert(event.locationInWindow, from: nil)
            guard let press, hypot(p.x - press.point.x, p.y - press.point.y) < 5,
                  let item = owner.hit(p), item.id == press.id else { previous = nil; return }
            if event.clickCount == 2 && previous == item.id {
                previous = nil
                owner.events.open(item)
            } else {
                previous = item.id
                owner.events.select(item)
            }
        }

        override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
        override func mouseMoved(with event: NSEvent) {
            preview(owner.hit(convert(event.locationInWindow, from: nil)))
        }
        override func mouseExited(with event: NSEvent) { preview(nil) }

        private func preview(_ item: PoolSlice?) {
            guard owner.hover != item?.id else { return }
            owner.hover = item?.id
            toolTip = item.map { "\($0.name) · \(owner.metric.text($0.value)) · \($0.share(of: owner.total))" }
        }
    }
}
