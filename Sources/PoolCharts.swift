import SwiftUI
import AppKit

extension PoolSlice {
    var chartSymbol: String {
        guard let node else { return "ellipsis.circle.fill" }
        return node.isFolder ? "folder.fill" : "doc.fill"
    }
}

struct PoolMap: View {
    let root: PoolSlice
    let metric: PoolMetric
    let active: Int
    let rowPreview: PoolSlice.ID?
    let events: PoolSelection
    @State private var hover: PoolSlice.ID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        GeometryReader { geo in
            let frames = PoolGeometry.tiles(root.children, in: CGRect(origin: .zero, size: geo.size))
            ForEach(Array(root.children.enumerated()), id: \.element.id) { index, item in
                let rect = frames[index]
                if min(rect.width, rect.height) > 4 {
                    let size = CGSize(width: rect.width - 3, height: rect.height - 3)
                    tile(item, index: index, size: size)
                        .frame(width: size.width, height: size.height)
                        .position(x: rect.midX, y: rect.midY)
                }
            }
            PoolChartPointer(events: events, metric: metric, total: root.value, hover: $hover) { point in
                guard let index = frames.firstIndex(where: {
                    min($0.width, $0.height) > 4 && $0.insetBy(dx: 1.5, dy: 1.5).contains(point)
                }) else { return nil }
                return root.children[index]
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .accessibilityHidden(true)
        }
        .clipped()
    }

    private func tile(_ item: PoolSlice, index: Int, size: CGSize) -> some View {
        let tint = PoolInk.tint(index, item)
        let focus = active == index
        let hovering = (hover ?? rowPreview) == item.id
        let emphasis = focus || hovering
        let shape = RoundedRectangle(cornerRadius: min(12, min(size.width, size.height) / 5), style: .continuous)
        let border = focus ? 2.0 : hovering ? 1.5 : 0.8
        let intensity = contrast == .increased ? 0.24 : focus ? 0.33 : hovering ? 0.28 : 0.22
        return shape.fill(LinearGradient(colors: [tint.opacity(intensity), tint.opacity(intensity * 0.38)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(alignment: .topLeading) {
                if size.width >= 43 && size.height >= 23 {
                    contents(item, size: size, tint: tint, focused: focus, hovering: hovering)
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(tint.opacity(emphasis || contrast == .increased ? 0.98 : 0.42), lineWidth: border))
            .overlay(shape.inset(by: border).strokeBorder(
                LinearGradient(colors: [.white.opacity(0.28), .clear], startPoint: .top, endPoint: .center),
                lineWidth: 0.8))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.13), value: hovering)
            .contentShape(shape)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(item.name)，\(metric.text(item.value))，占 \(item.share(of: root.value))")
            .accessibilityAddTraits(focus ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { events.select(item) }
            .accessibilityAction(named: "打开") { events.open(item) }
            .help("\(item.name) · \(metric.text(item.value)) · \(item.share(of: root.value))")
    }

    // 用格子实际可用宽高决定标签的详略，小格不拉伸，仍可悬停查看完整数据。
    private func contents(_ item: PoolSlice, size: CGSize, tint: Color, focused: Bool, hovering: Bool) -> some View {
        let roomy = size.width >= 154 && size.height >= 90
        let inset: CGFloat = roomy ? 11 : size.width >= 94 ? 8 : 5
        let showShare = size.width >= 94 && size.height >= 54
        return VStack(alignment: .leading, spacing: roomy ? 5 : 3) {
            HStack(spacing: 5) {
                if size.width >= 110 {
                    Image(systemName: item.chartSymbol)
                        .font(.system(size: roomy ? 13 : 11, weight: .medium)).foregroundStyle(tint)
                }
                Text(item.name).font(.system(size: roomy ? 14 : 11.5, weight: .semibold))
                    .truncationMode(.middle)
            }
            if showShare {
                Text(item.share(of: root.value))
                    .font(.system(size: roomy ? 15 : 11.5, weight: .medium, design: .rounded))
                    .foregroundStyle(tint).monospacedDigit()
            }
            if size.width >= 82 && size.height >= 87 && !item.children.isEmpty {
                miniMap(item, tint: tint, focused: focused, hovering: hovering).padding(.top, roomy ? 4 : 1)
            }
        }
        .lineLimit(1)
        .padding(.horizontal, inset).padding(.vertical, size.height >= 58 ? inset : 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func miniMap(_ item: PoolSlice, tint: Color, focused: Bool, hovering: Bool) -> some View {
        GeometryReader { geo in
            let frames = PoolGeometry.tiles(item.children, in: CGRect(origin: .zero, size: geo.size))
            ForEach(Array(item.children.enumerated()), id: \.element.id) { offset, child in
                let frame = frames[offset]
                if min(frame.width, frame.height) > 3 {
                    let radius = min(7, min(frame.width, frame.height) * 0.16)
                    let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
                    let strength = 0.26 - Double(offset % 4) * 0.045
                    shape.fill(LinearGradient(colors: [tint.opacity(strength), tint.opacity(strength * 0.65)],
                                              startPoint: .topLeading, endPoint: .bottomTrailing))
                        .overlay(shape.strokeBorder(tint.opacity(0.18), lineWidth: 0.7))
                        .overlay {
                            if (focused || hovering) && frame.width > 49 && frame.height > 21 {
                                VStack(spacing: 3) {
                                    Text(child.name).font(.system(size: 11, weight: .medium))
                                        .truncationMode(.middle).opacity(hovering ? 1 : 0.78)
                                    if hovering && frame.width > 82 && frame.height > 53 {
                                        Text(metric.text(child.value)).font(.system(size: 10.5))
                                            .monospacedDigit().opacity(0.76).minimumScaleFactor(0.8)
                                    }
                                }
                                .lineLimit(1).padding(.horizontal, 5)
                            }
                        }
                        .frame(width: frame.width - 2, height: frame.height - 2)
                        .position(x: frame.midX, y: frame.midY)
                }
            }
        }
    }
}

private struct PoolArc: Shape {
    private let inner, outer, gap: CGFloat
    private let start, end: Angle

    init(layout: RingLayout, sector: PoolGeometry.Sector) {
        inner = layout.inner(sector.band)
        outer = layout.outer(sector.band)
        gap = layout.gap(sector)
        start = .radians(sector.start + gap)
        end = .radians(sector.end - gap)
    }

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        var path = Path()
        path.addArc(center: center, radius: outer, startAngle: start, endAngle: end, clockwise: false)
        // 完整一圈时使用方向相反的两个闭合路径，避免描边在 12 点处留下直线。
        if gap == 0 {
            path.closeSubpath()
            path.move(to: CGPoint(x: center.x + inner * cos(end.radians), y: center.y + inner * sin(end.radians)))
        }
        path.addArc(center: center, radius: inner, startAngle: end, endAngle: start, clockwise: true)
        path.closeSubpath()
        return path
    }
}

struct PoolRings: View {
    let root: PoolSlice
    let title: String
    let metric: PoolMetric
    let focus: PoolChartFocus
    let rowPreview: PoolSlice.ID?
    let up: (() -> Void)?
    let events: PoolSelection
    @State private var hover: PoolSlice.ID?
    @State private var overCenter = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let sectors = PoolGeometry.rings(root)
        let levels = (sectors.map(\.band).max() ?? 0) + 1
        let preview = sectors.first { $0.id == (hover ?? rowPreview) }
        return GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            let layout = RingLayout(size: size, levels: levels)
            ZStack {
                ZStack {
                    ForEach(sectors) { sector in
                        arc(sector, layout: layout)
                    }
                }
                .frame(width: size, height: size)
                labels(sectors, layout: layout, available: geo.size.width)
                    .allowsHitTesting(false).accessibilityHidden(true)
                // 所有扇区都占用同样的外接矩形。让最上层统一命中，避免较晚绘制的扇区截获点击。
                PoolChartPointer(events: events, metric: metric, total: root.value, hover: $hover) { point in
                    layout.hit(point, in: sectors)
                }
                .frame(width: size, height: size)
                .accessibilityHidden(true)
                if let up {
                    Button(action: up) {
                        hub(layout, preview: preview)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .onHover { overCenter = $0 }
                    .help("返回上一级（⌘↑）")
                    .accessibilityLabel("\(title)，\(metric.text(root.value))，返回上一级")
                } else {
                    hub(layout, preview: preview).allowsHitTesting(false)
                }
            }
            .frame(width: size, height: size)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
    }

    private func hub(_ layout: RingLayout, preview: PoolGeometry.Sector?) -> some View {
        let diameter = max(0, layout.core * 2 - 6)
        let tint = preview.map { PoolInk.tint($0.group, $0.item) } ?? PoolInk.focus
        let glyph = preview?.item.chartSymbol ?? (up == nil ? (metric == .bytes ? "internaldrive" : "doc.on.doc") : "arrow.up")
        return Circle()
            .fill(LinearGradient(colors: [tint.opacity(0.08), PoolInk.surface], startPoint: .top, endPoint: .bottom))
            .overlay(Circle().strokeBorder(tint.opacity(overCenter ? 0.68 : 0.17), lineWidth: overCenter ? 1.5 : 0.8))
            .overlay {
                if diameter >= 54 {
                    VStack(spacing: diameter >= 115 ? 5 : 3) {
                        if diameter >= 86 {
                            Image(systemName: glyph).foregroundStyle(tint)
                                .font(.system(size: diameter >= 125 ? 17 : 13, weight: .medium))
                        }
                        Text(overCenter ? "返回上一级" : preview?.item.name ?? title)
                            .font(.system(size: diameter >= 125 ? 12 : 11, weight: .medium))
                            .truncationMode(.middle).foregroundStyle(PoolInk.muted)
                        Text(metric.text(preview?.item.value ?? root.value))
                            .font(.system(size: min(21, max(12, diameter * 0.135)), weight: .semibold, design: .rounded))
                            .monospacedDigit().minimumScaleFactor(0.65)
                        if diameter >= 95, let preview {
                            Text(preview.item.share(of: root.value))
                                .font(.system(size: 11, weight: .semibold)).monospacedDigit().foregroundStyle(tint)
                        }
                    }
                    .frame(width: diameter * 0.84).lineLimit(1)
                }
            }
            .frame(width: diameter, height: diameter)
    }

    /// 空间足够时用引线。窄窗口仅在环宽和扇区长度都够时添加标签。
    private func labels(_ sectors: [PoolGeometry.Sector], layout: RingLayout, available: CGFloat) -> some View {
        let size = layout.size
        let margin = (available - size) / 2
        let center = size / 2
        let middle = layout.core + layout.step / 2
        let outside = margin >= 84 && size >= 140
        let width = max(1, min(155, margin - 21))
        var occupied: [CGPoint] = []
        let items = sectors.filter { sector in
            guard sector.band == 0, sector.end - sector.start > 0.32 else { return false }
            let angle = (sector.start + sector.end) / 2
            if !outside {
                // 横排百分比在环的两侧沿半径方向占用的空间更多。
                let required = abs(cos(angle)) * 46 + abs(sin(angle)) * 18
                return layout.step > required + 2 && (sector.end - sector.start) * middle > 62
            }
            let point = CGPoint(x: cos(angle) < 0 ? 0 : 1, y: sin(angle) * max(0, layout.radius - 19))
            if occupied.contains(where: { $0.x == point.x && abs($0.y - point.y) < 40 }) { return false }
            occupied.append(point)
            return true
        }

        return ZStack {
            ForEach(items.prefix(3)) { sector in
                let angle = (sector.start + sector.end) / 2
                let tint = PoolInk.tint(sector.group, sector.item)
                let right = cos(angle) >= 0
                let y = center + sin(angle) * max(0, layout.radius - 19)
                if outside {
                    let band = sectors.last { $0.group == sector.group && angle >= $0.start && angle < $0.end }?.band ?? 0
                    let origin = CGPoint(x: center + cos(angle) * layout.outer(band), y: center + sin(angle) * layout.outer(band))
                    Path { line in
                        line.move(to: origin)
                        line.addLine(to: CGPoint(x: right ? size + 8 : -8, y: y))
                    }.stroke(tint.opacity(0.5), lineWidth: 0.8)
                    Circle().fill(tint).frame(width: 4, height: 4).position(origin)
                    VStack(alignment: right ? .leading : .trailing, spacing: 2) {
                        Text(sector.item.name).lineLimit(1).truncationMode(.middle).foregroundStyle(.primary)
                        Text(sector.item.share(of: root.value)).monospacedDigit().foregroundStyle(tint)
                    }
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: width, alignment: right ? .leading : .trailing)
                    .position(x: right ? size + 14 + width / 2 : -14 - width / 2, y: y)
                } else {
                    Text(sector.item.share(of: root.value))
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded)).monospacedDigit()
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(Capsule().fill(PoolInk.surface.opacity(0.9)))
                        .position(x: center + cos(angle) * middle, y: center + sin(angle) * middle)
                }
            }
        }.frame(width: size, height: size)
    }

    private func arc(_ sector: PoolGeometry.Sector, layout: RingLayout) -> some View {
        let item = sector.item
        let shape = PoolArc(layout: layout, sector: sector)
        let color = PoolInk.tint(sector.group, root.children[sector.group])
        let chosen = item.id == focus.item.id
        let focused = chosen || item.id == (hover ?? rowPreview)
        let inBranch = focus.ancestors.contains { $0.id == item.id }
        let strength = (inBranch ? 0.96 : focus.group == sector.group ? 0.87 : 0.75) - 0.105 * Double(sector.band)
        let opacity = item.node == nil ? 0.32 : strength - 0.055 * Double(sector.sibling % 3)
        let paint = RadialGradient(colors: [color.opacity(focused ? 1.0 : opacity),
                                             color.opacity(focused ? 0.90 : opacity * 0.84)],
                                   center: .center, startRadius: layout.inner(sector.band), endRadius: layout.outer(sector.band))
        let outline = contrast == .increased ? 1.0 : chosen ? 0.78 : 0.5
        return shape.fill(paint)
            .overlay(shape.stroke(Color.primary.opacity(focused ? outline : 0),
                                  style: StrokeStyle(lineWidth: chosen ? 1.6 : 1.1, lineJoin: .round)))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: focused)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("第 \(sector.band + 1) 层，\(item.name)，\(metric.text(item.value))，占 \(item.share(of: root.value))")
            .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { events.select(item) }
            .accessibilityAction(named: "打开") { events.open(item) }
    }
}
