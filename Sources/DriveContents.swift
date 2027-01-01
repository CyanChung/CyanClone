import SwiftUI

/// 仅在展开排行、显示气泡或打开详情时加载一级项目。
struct DriveContents: View {
    let volume: Volume
    let bubbles: Bool
    var beforeOpen: (() -> Void)? = nil
    @EnvironmentObject private var lib: LibraryStore
    @State private var result: PoolSlice?
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        Group {
            if let result {
                if result.children.isEmpty {
                    Text(volume.root.childCount == 0 ? "没有已索引的子项" : "暂无可统计大小的项目")
                        .foregroundStyle(.secondary)
                } else if bubbles {
                    bubbleArea(result)
                } else {
                    VStack(spacing: 0) {
                        ForEach(result.children.prefix(3)) { item in
                            Button {
                                beforeOpen?()
                                lib.openVolume(volume, at: item.node)
                            } label: {
                                PoolItemLabel(item: item, total: result.value)
                            }
                            .buttonStyle(.plain)
                            .help(itemHint(item, of: result.value))
                        }
                        Spacer(minLength: 0)
                    }
                }
            } else if failed {
                Button("读取失败，重试") { attempt += 1 }
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .font(.system(size: 12))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: attempt) {
            guard result == nil else { return }
            failed = false
            do {
                let root = try await PoolAnalysis(metric: .bytes).read(volume.root, card: true)
                if !Task.isCancelled { result = root }
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }

    private func itemHint(_ item: PoolSlice, of total: Int64) -> String {
        "\(item.name) · \(Fmt.bytes(item.value))\n占已索引容量的 \(item.share(of: total)) · 在目录中查看"
    }

    private func bubbleArea(_ root: PoolSlice) -> some View {
        GeometryReader { geo in
            let placed = CirclePacker.pack(root.children.map(\.value), in: geo.size)
            ForEach(placed) { spot in
                let item = root.children[spot.index]
                Button { lib.openVolume(volume, at: item.node) } label: {
                    PoolBubble(item: item, spot: spot, total: root.value)
                }
                .buttonStyle(.plain)
                .help(itemHint(item, of: root.value))
                .position(spot.center)
            }
        }
    }
}

private struct PoolItemLabel: View {
    let item: PoolSlice
    let total: Int64
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isFolder = item.node?.isFolder == true
        let fraction = total > 0 ? min(1, Double(item.value) / Double(total)) : 0
        HStack(spacing: 6) {
            Image(systemName: isFolder ? "folder.fill" : "doc.fill")
                .font(.system(size: 12))
                .foregroundStyle((isFolder ? PoolInk.ink(0x319CEC, 0x5EBCFF) : PoolInk.secondary).gradient)
                .frame(width: 15)
            Text(item.name).lineLimit(1).truncationMode(.middle)
                .foregroundStyle(hovered ? PoolInk.focus : .primary)
            Spacer(minLength: 0)
            ZStack {
                if hovered {
                    Text(item.share(of: total)).font(.system(size: 11,weight: .medium))
                        .foregroundStyle(PoolInk.focus).monospacedDigit()
                } else {
                    Capsule().fill(PoolInk.rule)
                        .overlay(alignment: .leading) {
                            Capsule().fill(PoolInk.accent.opacity(0.72)).frame(width: 52 * fraction)
                        }.frame(height: 4)
                }
            }.frame(width: 52)
            Text(Fmt.bytes(item.value)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.82)
                .foregroundStyle(hovered ? PoolInk.focus : PoolInk.muted)
                .frame(width: 65, alignment: .trailing)
        }
        .frame(height: 26)
        .background {
            RoundedRectangle(cornerRadius: 6).fill(PoolInk.focus.opacity(hovered ? 0.08 : 0))
                .padding(.horizontal, -5)
        }
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.name)，\(Fmt.bytes(item.value))，占比 \(item.share(of: total))")
    }
}

// 悬停只更新当前气泡的描边和标签，不再执行装箱。
private struct PoolBubble: View {
    let item: PoolSlice
    let spot: CirclePacker.Spot
    let total: Int64
    @State private var hovered = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var tint: Color { PoolInk.tint(spot.index, item) }
    private var radius: CGFloat { spot.radius }

    var body: some View {
        let light = scheme == .light
        VStack(spacing: 2) {
            Image(systemName: item.node == nil ? "ellipsis" : item.node?.isFolder == true ? "folder.fill" : "doc.fill")
                .foregroundStyle(tint.gradient).font(.system(size: min(16, radius * 0.48)))
            if radius >= 25 {
                Text(item.name).font(.system(size: radius > 40 ? 12 : 11, weight: .semibold))
                    .lineLimit(1).truncationMode(.middle).minimumScaleFactor(0.88)
                if radius >= 35 {
                    Text(hovered ? item.share(of: total) : Fmt.bytes(item.value))
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .monospacedDigit().foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.84)
                }
            }
        }
        .frame(width: radius * 1.65)
        .frame(width: radius * 2, height: radius * 2)
        .background {
            Circle().fill(RadialGradient(colors: [tint.opacity(light ? 0.025 : 0.17),
                                                  tint.opacity(light ? 0.10 : 0.08), tint.opacity(0.24)],
                                          center: UnitPoint(x: 0.32, y: 0.22),
                                          startRadius: 0, endRadius: radius * 1.48))
            Circle().fill(tint.opacity(hovered ? 0.10 : 0))
            Circle().strokeBorder(tint.opacity(hovered ? 0.95 : 0.44), lineWidth: hovered ? 1.6 : 0.8)
            Circle().inset(by: 2).trim(from: 0.565, to: 0.765)
                .stroke(.white.opacity(light ? 0.72 : 0.20), style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
        }
        .contentShape(Circle())
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovered)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.name)，\(Fmt.bytes(item.value))，占比 \(item.share(of: total))")
    }
}

enum CirclePacker {
    struct Spot: Identifiable {
        let index: Int
        let center: CGPoint
        let radius: CGFloat
        var id: Int { index }
    }

    /// 按字节数算面积装箱；放不下就整体缩小半径重试，保证不会只剩一个圆
    static func pack(_ bytes: [Int64], in size: CGSize) -> [Spot] {
        guard !bytes.isEmpty, size.width > 40, size.height > 40 else { return [] }
        let total = max(bytes.reduce(0.0) { $0 + Double($1) }, 1)
        let targetArea = size.width * size.height * 0.54
        let areaPerByte = targetArea / Double(total)
        let maxRadius = min(size.width, size.height) * 0.44

        let baseRadii = bytes.map { value -> CGFloat in
            let raw = CGFloat(sqrt(Double(max(value, 1)) * areaPerByte / .pi))
            return min(max(raw, 11), maxRadius)
        }
        // 需要显示的气泡（太小的直接不画，免得变成莫名其妙的小点）
        let wantedIndices = Set(baseRadii.enumerated().filter { $0.element >= 15 }.map { $0.offset })
        guard !wantedIndices.isEmpty else { return [] }

        let scales: [CGFloat] = [1, 0.94, 0.88, 0.82, 0.76, 0.70, 0.64, 0.58, 0.52, 0.46, 0.40, 0.34, 0.28]
        var best: [Spot] = []
        var bestScore = -1

        for scale in scales {
            let radii = baseRadii.map { $0 * scale }
            let placed = attempt(radii: radii, in: size)
            let placedIndices = Set(placed.map { $0.index })
            let score = wantedIndices.intersection(placedIndices).count
            if score > bestScore {
                bestScore = score
                best = placed
            }
            if wantedIndices.isSubset(of: placedIndices) { return placed }
        }
        return best
    }

    private static func attempt(radii: [CGFloat], in size: CGSize) -> [Spot] {
        var placements: [Spot] = []
        let center = CGPoint(x: size.width / 2, y: size.height / 2)

        for (index, radius) in radii.enumerated() {
            if radius < 15 { continue }
            if placements.isEmpty {
                placements.append(Spot(index: index, center: center, radius: radius))
                continue
            }
            var found: CGPoint?
            var angle: CGFloat = 0
            var distance: CGFloat = radius + 2
            var guardCount = 0

            while found == nil && guardCount < 5000 {
                guardCount += 1
                angle += 0.3
                if angle > .pi * 2 {
                    angle -= .pi * 2
                    distance += 3
                }
                let point = CGPoint(x: center.x + cos(angle) * distance,
                                    y: center.y + sin(angle) * distance)
                if point.x - radius < 0 || point.x + radius > size.width { continue }
                if point.y - radius < 0 || point.y + radius > size.height { continue }

                var collides = false
                for other in placements {
                    let dx = point.x - other.center.x
                    let dy = point.y - other.center.y
                    if sqrt(dx * dx + dy * dy) < radius + other.radius + 2 {
                        collides = true
                        break
                    }
                }
                if !collides { found = point }
            }
            if let point = found {
                placements.append(Spot(index: index, center: point, radius: radius))
            }
        }
        return placements
    }
}
