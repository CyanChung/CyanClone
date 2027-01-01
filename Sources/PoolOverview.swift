import SwiftUI

struct PoolSummary: View {
    let inventory: PoolInventory
    private var total: PoolSpace? { PoolSpace(capacity: inventory.capacity, free: inventory.free) }
    private var devices: Int { inventory.visible.lazy.filter { $0.volume.isDevice }.count }
    private var folders: Int { inventory.visible.reduce(0) { $0 + $1.volume.folderCount } }

    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.width < 750
            let margin: CGFloat = compact ? 15 : 24
            let gap: CGFloat = compact ? 14 : 26
            let diameter: CGFloat = compact ? 72 : 80
            HStack(spacing: gap) {
                if let space = total {
                    HStack(spacing: compact ? 12 : 19) {
                        PoolDial(space: space).frame(width: diameter, height: diameter)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("可用空间").font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(.white.opacity(0.83))
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                PoolAmount(value: Fmt.bytes(space.free), size: compact ? 24 : 30)
                                    .layoutPriority(1)
                                Text("/ \(Fmt.bytes(space.capacity))")
                                    .font(.system(size: compact ? 12 : 14, weight: .medium, design: .rounded))
                                    .foregroundStyle(.white.opacity(0.69)).minimumScaleFactor(0.78)
                            }.lineLimit(1)
                        }
                    }
                    .frame(width: (geo.size.width - 2 * margin) * (compact ? 0.43 : 0.42), alignment: .leading)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(inventory.spaceCount) 个卷，可用 \(Fmt.bytes(space.free))，共 \(Fmt.bytes(space.capacity))，已用 \(space.usageText)")
                    .help("上次扫描 · \(inventory.spaceCount) 个卷\n已用 \(Fmt.bytes(space.used))，共 \(Fmt.bytes(space.capacity))\n仅汇总有完整容量记录的卷，同一卷按最新有效记录统计一次。")
                    rule
                }
                metric("已索引容量", value: Fmt.bytes(inventory.indexed), compact: compact)
                    .help("\(devices) 份整盘 · \(inventory.visible.count - devices) 个文件夹\n当前筛选范围内各份索引的大小合计，重叠范围会重复统计。")
                rule
                metric("项目总数", value: Fmt.count(inventory.items), compact: compact)
                    .help("\(Fmt.count(inventory.items - folders)) 个文件 · \(Fmt.count(folders)) 个文件夹")
            }
            .padding(.horizontal, margin)
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .frame(height: 106)
        .foregroundStyle(.white)
        .background(PoolBackdrop())
        .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous).strokeBorder(.white.opacity(0.11)))
        .shadow(color: Color(poolRGB: 0x0A2137).opacity(0.09), radius: 5, y: 2)
    }

    private var rule: some View {
        LinearGradient(colors: [.clear, .white.opacity(0.23), .white.opacity(0.23), .clear],
                       startPoint: .top, endPoint: .bottom).frame(width: 1, height: 57)
    }

    private func metric(_ name: String, value: String, compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 7 : 10) {
            Text(name).font(.system(size: 12)).foregroundStyle(.white.opacity(0.74))
            PoolAmount(value: value, size: compact ? 19 : 22)
                .foregroundStyle(.white.opacity(0.94))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct PoolAmount: View {
    let value: String
    let size: CGFloat

    var body: some View {
        let parts = value.split(separator: " ", maxSplits: 1)
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(String(parts.first ?? "")).font(.system(size:size,weight:.semibold,design:.rounded))
                .monospacedDigit().tracking(-0.3).minimumScaleFactor(0.72)
            if parts.count == 2 {
                Text(String(parts[1])).font(.system(size:size * 0.64, weight:.semibold,design:.rounded))
                    .opacity(0.86).fixedSize()
            }
        }.lineLimit(1).accessibilityElement(children:.ignore).accessibilityLabel(value)
    }
}

extension View {
    func poolSurface(hover: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
        return background(PoolInk.surface)
            .clipShape(shape)
            .overlay(shape.strokeBorder(hover ? PoolInk.accent.opacity(0.58) : PoolInk.rule))
            .shadow(color: PoolInk.ink(0x203A54,0x000000).opacity(hover ? 0.09 : 0.045),
                    radius: hover ? 7 : 3, y: hover ? 3 : 1)
    }
}

private struct PoolMeter: View {
    let fraction: Double
    var warning = false
    var compact = false

    var body: some View {
        Canvas { ctx, size in
            let bounds = CGRect(origin: .zero, size: size)
            let shape = Path(roundedRect: bounds,cornerRadius: size.height/2)
            ctx.fill(shape, with: .color(PoolInk.ink(0xE8EDF2, 0x37404D)))
            let edge = size.width * min(max(0,fraction),1)
            guard edge > 0 else { return }
            let colors = warning ? [0xFFBB52,0xFB8240,0xF16935] : [0x397EE0,0x18A5BB,0x1AB7A4]
            ctx.clip(to: shape)
            let colored = Path(roundedRect: CGRect(x:0,y:0,width:edge,height:size.height),
                               cornerRadius:min(edge/2,size.height/2))
            ctx.fill(colored, with: .linearGradient(Gradient(colors: colors.map(Color.init(poolRGB:))),
                                                   startPoint:.zero, endPoint:CGPoint(x:edge,y:0)))
            if !compact {
                for i in 1...9 {
                    let x = size.width * CGFloat(i) / 10
                    let slit = CGRect(x:x - 0.5, y:0, width:1, height:size.height)
                    ctx.fill(Path(slit),with: .color(PoolInk.surface.opacity(x < edge ? 0.46 : 0.85)))
                }
                ctx.stroke(shape,with:.color(.black.opacity(0.07)),lineWidth:1)
            }
        }
        .accessibilityHidden(true)
    }
}

struct PoolActionStyle: ButtonStyle {
    enum Kind { case quiet, filled, soft, neutral, row }
    var kind: Kind = .quiet

    func makeBody(configuration: Configuration) -> some View {
        ActionLabel(kind:kind, configuration:configuration)
    }

    private struct ActionLabel: View {
        let kind: Kind
        let configuration: Configuration
        @State private var hovered = false
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        private var active: Bool { enabled && hovered }

        private var foreground: Color {
            switch kind {
            case .filled: return .white
            case .soft: return PoolInk.focus
            case .quiet: return active ? PoolInk.focus : PoolInk.muted
            case .neutral, .row: return active ? PoolInk.focus : .primary
            }
        }

        private var background: Color {
            switch kind {
            case .filled: return Color(poolRGB: active ? 0x006A74 : 0x007D86)
            case .soft: return PoolInk.focus.opacity(active ? 0.18 : 0.095)
            case .quiet: return PoolInk.focus.opacity(active ? 0.09 : 0)
            case .neutral: return Color.primary.opacity(active ? 0.088 : 0.055)
            case .row: return PoolInk.accent.opacity(active ? 0.065 : 0)
            }
        }

        var body: some View {
            configuration.label
                .foregroundStyle(foreground)
                .background(RoundedRectangle(cornerRadius:8,style:.continuous).fill(background))
                .contentShape(Rectangle())
                .brightness(configuration.isPressed ? -0.08 : 0)
                .opacity(enabled ? 1 : 0.42)
                .scaleEffect(!reduceMotion && configuration.isPressed ? 0.97 : 1)
                .onHover { hovered = $0 }
                .animation(reduceMotion ? nil : .easeOut(duration:0.13),value:active)
                .animation(reduceMotion ? nil : .easeOut(duration:0.09),value:configuration.isPressed)
        }
    }
}

private struct SourceTitle: View {
    let source: PoolSource
    var compact = false
    var showScanColumn = false
    @EnvironmentObject private var lib: LibraryStore
    @State private var hovering = false
    private var volume: Volume { source.volume }

    // 只补充当前排序需要的值。列表已有对应列时不再重复。
    private var context: String? {
        if lib.poolOrder == .recent && !showScanColumn { return volume.scannedText }
        if lib.poolOrder == .indexed && !compact && source.space != nil {
            return "已索引 \(Fmt.bytes(volume.totalBytes))"
        }
        guard source.sharesName else { return nil }
        if volume.hasCustomName && volume.displayName != volume.name { return volume.name }
        if !volume.isDevice { return URL(fileURLWithPath: volume.path).deletingLastPathComponent().path }
        if !volume.deviceModel.isEmpty { return volume.deviceModel }
        return showScanColumn ? nil : volume.scannedText
    }

    var body: some View {
        let detail = context
        Button { lib.openVolume(volume) } label: {
            HStack(spacing: compact ? 9 : 12) {
                PoolSourceArt(volume: volume, online: source.online)
                    .frame(width: compact ? 32 : 46, height: compact ? 32 : 46)
                VStack(alignment: .leading, spacing: 4) {
                    Text(volume.displayName).font(.system(size: compact ? 13 : 16, weight: .semibold))
                        .foregroundStyle(hovering ? PoolInk.focus : Color.primary)
                    if !compact || volume.root.partial || detail != nil {
                        HStack(spacing: 8) {
                            if !compact { PoolStatus(source: source) }
                            if volume.root.partial {
                                Text("部分索引").foregroundStyle(PoolInk.warning)
                                    .font(.system(size: 11, weight: .medium)).fixedSize()
                            }
                            if let detail {
                                Text(detail).foregroundStyle(PoolInk.secondary)
                                    .font(.system(size: 11)).monospacedDigit().minimumScaleFactor(0.88)
                            }
                        }
                    }
                }
                .lineLimit(1).truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help([volume.displayName, volume.hasCustomName ? "原名 \(volume.name)" : "",
               volume.path, volume.deviceSummary, volume.deviceSerial,
               "\(volume.scope.title) · \(volume.depthText) · \(Fmt.count(volume.itemCount)) 项",
               volume.scannedText].filter { !$0.isEmpty }.joined(separator: "\n"))
        .accessibilityLabel("浏览\(volume.displayName)，\(source.online ? "在线" : "离线")\(volume.root.partial ? "，部分索引" : "")")
        .accessibilityValue(detail ?? "")
    }
}

struct DriveCard: View {
    let source: PoolSource
    let layout: PoolLayout
    let showRanking: Bool
    var wide = false
    let inspect: () -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var volume: Volume { source.volume }
    private var expanded: Bool { layout == .bubbles || showRanking }
    private var tint: Color {
        guard volume.isDevice else { return PoolInk.folder }
        return source.space?.isLow == true ? PoolInk.warning : source.online ? PoolInk.accent : PoolInk.secondary
    }

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if wide {
                    HStack(spacing: 24) {
                        if expanded {
                            VStack(spacing: 15) {
                                header
                                space
                            }
                            PoolInk.rule.frame(width: 1, height: 100)
                            contents
                        } else {
                            header
                            space
                        }
                    }
                } else {
                    VStack(spacing: 15) {
                        header
                        space
                        if expanded { contents }
                    }
                }
            }
            .padding(.horizontal, 17).padding(.top, 16).padding(.bottom, expanded ? 12 : 16)
            PoolInk.rule.frame(height: 1).padding(.horizontal, 17)
            HStack(spacing: 6) {
                PoolDetailsButton(source: source, layout: layout)
                Spacer(minLength: 0)
                PoolRowActions(source: source, inspect: inspect, compact: false)
            }
            .padding(.horizontal, 13).frame(height: 46)
        }
        .background(alignment: .topLeading) {
            RadialGradient(colors: [tint.opacity(hovering ? 0.13 : 0.073), .clear],
                           center: UnitPoint(x: 0.05, y: -0.10), startRadius: 0, endRadius: 148)
                .allowsHitTesting(false)
        }
        .poolSurface(hover: hovering)
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hovering)
        .contextMenu { DriveActions(source: source) }
    }

    private var header: some View {
        HStack(spacing: 6) {
            SourceTitle(source: source)
            DriveMenu(source: source)
        }.frame(height: 46)
    }

    private var contents: some View {
        // 排行折叠时不挂载 DriveContents，也不触发快照查询。
        DriveContents(volume: volume, bubbles: layout == .bubbles)
            .id(ObjectIdentifier(volume.root))
            .frame(height: layout == .bubbles ? 148 : 78)
    }

    private var space: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let space = source.space {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    PoolAmount(value: Fmt.bytes(space.free), size: 21)
                        .foregroundStyle(space.isLow ? PoolInk.warning : Color.primary)
                    Text("可用").foregroundStyle(PoolInk.muted)
                    if space.isLow {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(PoolInk.warning)
                            .accessibilityLabel("空间紧张")
                    }
                    Spacer(minLength: 2)
                    Text("共 \(Fmt.bytes(space.capacity))").foregroundStyle(PoolInk.secondary)
                        .minimumScaleFactor(0.82)
                }
                PoolMeter(fraction: space.fraction, warning: space.isLow).frame(height: 6)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    PoolAmount(value: Fmt.bytes(volume.totalBytes), size: 21)
                    Text("已索引").foregroundStyle(PoolInk.muted)
                    Spacer(minLength: 2)
                    if volume.isDevice {
                        Text(volume.capacityText == nil ? "容量未知" : "余量未知")
                            .foregroundStyle(PoolInk.secondary)
                    } else {
                        Text("\(Fmt.count(volume.itemCount)) 项").foregroundStyle(PoolInk.secondary)
                            .minimumScaleFactor(0.82)
                    }
                }
            }
        }
        .frame(height: 42, alignment: .top)
        .font(.system(size: 12)).lineLimit(1).monospacedDigit()
        .contentShape(Rectangle()).help(spaceHelp)
        .accessibilityElement(children: .combine)
        .accessibilityHint(spaceHelp)
    }

    private var spaceHelp: String {
        guard let space = source.space else {
            return volume.isDevice ? "上次扫描未记录完整的空间信息，连接原盘后可重新同步" : "文件夹索引，未计入硬盘总容量"
        }
        return "扫描时已用 \(Fmt.bytes(space.used))（\(space.usageText)），可用 \(Fmt.bytes(space.free))"
    }
}

private struct PoolRowActions: View {
    let source: PoolSource
    let inspect: () -> Void
    let compact: Bool
    @EnvironmentObject private var lib: LibraryStore

    var body: some View {
        HStack(spacing: compact ? 3 : 7) {
            if compact { PoolDetailsButton(source: source, layout: .list) }
            Button { lib.rescan(source.volume) } label: {
                Image(systemName: "arrow.triangle.2.circlepath").frame(width: 26, height: 26)
            }
            .disabled(!source.online || !lib.canEditPool)
            .accessibilityLabel("同步\(source.volume.displayName)")
            .help(source.online ? "按上次的范围同步 · \(source.volume.depthText)" : "连接原硬盘后可同步")
            Button(action: inspect) {
                Image(systemName: "chart.pie").frame(width: 26, height: 26)
            }
            .help("分析空间占用").accessibilityLabel("分析\(source.volume.displayName)")
            Button { lib.openVolume(source.volume) } label: {
                if compact {
                    Image(systemName: "folder").frame(width: 26, height: 26)
                } else {
                    HStack(spacing: 5) {
                        Text("浏览")
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                    }.padding(.horizontal, 10).frame(height: 26)
                }
            }
            .buttonStyle(PoolActionStyle(kind: .soft))
            .help("浏览目录，硬盘离线时也可使用")
            .accessibilityLabel("浏览\(source.volume.displayName)")
            if compact { DriveMenu(source: source) }
        }
        .font(.system(size: 12.5, weight: .medium)).buttonStyle(PoolActionStyle()).fixedSize()
    }
}

struct PoolList: View {
    let sources: [PoolSource]
    let showScan: Bool
    let inspect: (PoolSource) -> Void

    var body: some View {
        LazyVStack(spacing: 0) {
            Section {
                ForEach(sources) { source in
                    PoolListRow(source: source, showScan: showScan) { inspect(source) }.id(source.id)
                    if source.id != sources.last?.id { PoolInk.rule.frame(height: 1).padding(.horizontal, 15) }
                }
            } header: {
                HStack(spacing: showScan ? 12 : 7) {
                    Text("硬盘或文件夹").frame(maxWidth: .infinity, alignment: .leading)
                    Text("状态").frame(width: 51)
                    Text("可用 / 总容量").frame(width: showScan ? 163 : 123, alignment: .leading)
                    Text("已索引").frame(width: showScan ? 90 : 82, alignment: .trailing)
                    if showScan {
                        Text("上次扫描").frame(width: 121, alignment: .trailing)
                    }
                    Text("操作").frame(width: 147)
                }
                .font(.system(size: 11.5, weight: .medium)).foregroundStyle(PoolInk.muted)
                .padding(.horizontal, 14).frame(height: 35)
                .background(PoolInk.panel).overlay(alignment: .bottom) { PoolInk.rule.frame(height: 1) }
            }
        }
        .poolSurface()
    }
}

private struct PoolListRow: View {
    let source: PoolSource
    let showScan: Bool
    let inspect: () -> Void
    @State private var hovering = false

    var body: some View {
        let volume = source.volume
        HStack(spacing: showScan ? 12 : 7) {
            SourceTitle(source: source, compact: true, showScanColumn: showScan)
            PoolStatus(source: source).frame(width: 51)
            VStack(alignment: .leading, spacing: 5) {
                if let space = source.space {
                    HStack(spacing: 4) {
                        if space.isLow { Image(systemName: "exclamationmark.triangle.fill").font(.caption) }
                        Text("\(Fmt.bytes(space.free)) / \(Fmt.bytes(space.capacity))").minimumScaleFactor(0.85)
                    }.foregroundStyle(space.isLow ? PoolInk.warning : .primary)
                    PoolMeter(fraction: space.fraction, warning: space.isLow, compact: true).frame(height: 4)
                } else if let capacity = volume.capacityText {
                    Text("未知 / \(capacity)").foregroundStyle(.secondary)
                } else {
                    Text(volume.isDevice ? "容量未知" : "文件夹").foregroundStyle(.secondary)
                }
            }
            .frame(width: showScan ? 163 : 123, alignment: .leading)
            .help((source.space.map { "已用 \($0.usageText) · " } ?? "") + "扫描于 \(volume.scannedText)")
            Text(Fmt.bytes(volume.totalBytes)).fontWeight(.medium)
                .frame(width: showScan ? 90 : 82, alignment: .trailing)
                .help("\(Fmt.count(volume.itemCount)) 项")
            if showScan {
                Text(volume.scannedText).font(.system(size: 11.5))
                    .monospacedDigit().foregroundStyle(PoolInk.muted).minimumScaleFactor(0.9)
                    .frame(width: 121, alignment: .trailing)
            }
            PoolRowActions(source: source, inspect: inspect, compact: true).frame(width: 147, alignment: .trailing)
        }
        .lineLimit(1).font(.system(size: 12)).monospacedDigit()
        .frame(height: 49).padding(.horizontal, 14)
        .background(RoundedRectangle(cornerRadius: 9, style:.continuous)
            .fill(PoolInk.accent.opacity(hovering ? 0.078 : 0)).padding(.horizontal,5).padding(.vertical,3))
        .onHover { hovering = $0 }
        .contextMenu { DriveActions(source: source) }
    }
}
