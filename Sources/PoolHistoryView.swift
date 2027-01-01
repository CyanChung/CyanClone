import SwiftUI

/// 行是扫描时的同名一级目录，列是相邻两次扫描。未记录的目录不能当作零字节处理。
struct PoolHistoryView: View {
    let volume: Volume
    let entries: [ScanHistoryEntry]
    @State private var selection: UUID?
    @State private var directory: String?
    @State private var showsMatrix = false
    @State private var showsUnchanged = false
    @State private var showsGuide = false

    // 保留窗口滑动后，原选中项可能已变成第一条，不能再取它的上一条。
    private var currentIndex: Int {
        guard let index = entries.firstIndex(where: { $0.id == selection }), index > 0 else {
            return max(0, entries.count - 1)
        }
        return index
    }

    private var names: [String] {
        var peaks: [String: Int64] = [:]
        for entry in entries {
            for (name, size) in entry.directories ?? [:] {
                peaks[name] = max(peaks[name] ?? 0, size)
            }
        }
        return peaks.keys.sorted {
            let lhs = peaks[$0] ?? 0, rhs = peaks[$1] ?? 0
            return lhs == rhs ? $0 < $1 : lhs > rhs
        }
    }

    private func value(_ entry: ScanHistoryEntry, _ name: String?) -> Int64? {
        if let name { return entry.directories?[name] }
        return entry.totalBytes
    }

    private func delta(_ index: Int, _ name: String?) -> Int64? {
        guard index > 0, let before = value(entries[index - 1], name),
              let after = value(entries[index], name) else { return nil }
        return after - before
    }

    private func changeText(_ change: Int64?) -> String {
        guard let change else { return "缺测" }
        if change == 0 { return "不变" }
        return (change > 0 ? "+" : "−") + Fmt.bytes(abs(change))
    }

    private func hue(_ change: Int64?) -> Color {
        guard let change, change != 0 else { return PoolInk.muted }
        return change > 0 ? PoolInk.palette[0] : PoolInk.palette[1]
    }

    private func size(_ index: Int, _ name: String?) -> String {
        guard let bytes = value(entries[index], name) else { return "缺测" }
        if bytes >= 1_000_000_000_000 {
            return String(format: "%.4f TB", Double(bytes) / 1e12)
        }
        return Fmt.bytes(bytes)
    }

    private func exactSizes(_ index: Int, _ name: String?) -> String {
        [index - 1, index].map { i in
            guard let bytes = value(entries[i], name) else { return "缺测" }
            return "\(bytes.formatted()) 字节"
        }.joined(separator: " → ")
    }

    private static let timestamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy/MM/dd HH:mm:ss"
        return formatter
    }()

    private func interval(_ index: Int) -> String {
        let before = Self.timestamp.string(from: entries[index - 1].scannedAt)
        let after = Self.timestamp.string(from: entries[index].scannedAt)
        return "\(before)  →  \(after)"
    }

    /// 同日省去第二个日期。跨年保留年份，同一分钟内保留秒数。
    private func labels(_ index: Int) -> (before: String, after: String) {
        let before = entries[index - 1].scannedAt, after = entries[index].scannedAt
        let calendar = Calendar.current
        let sameDay = calendar.isDate(before, inSameDayAs: after)
        let includeYear = !calendar.isDate(before, equalTo: after, toGranularity: .year)
            || !calendar.isDate(after, equalTo: Date(), toGranularity: .year)
        let showSeconds = calendar.isDate(before, equalTo: after, toGranularity: .minute)
        let minute = Date.FormatStyle().hour().minute()
        let time = showSeconds ? minute.second() : minute
        let stamp = includeYear ? time.year().month(.twoDigits).day(.twoDigits) : time.month(.twoDigits).day(.twoDigits)
        return (before.formatted(stamp), after.formatted(sameDay ? time : stamp))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            if entries.count >= 2 {
                let index = currentIndex
                let rows = names
                summary(index)
                PoolInk.rule.frame(height: 1)
                controls(index)
                if showsMatrix && entries.count > 2 {
                    matrix(index, rows: rows)
                } else {
                    comparison(index, rows: rows)
                }
            } else {
                baseline
            }
        }
        .padding(18)
    }

    private var baseline: some View {
        VStack(spacing: 16) {
            Image(systemName: entries.isEmpty ? "clock" : "clock.badge.checkmark")
                .font(.system(size: 29, weight: .medium)).symbolRenderingMode(.hierarchical)
                .foregroundStyle(PoolInk.focus)
                .frame(width: 58, height: 58)
                .background(Circle().fill(PoolInk.focus.opacity(0.09)))
                .overlay(Circle().strokeBorder(PoolInk.focus.opacity(0.12)))
            VStack(spacing: 6) {
                Text(entries.isEmpty ? "尚无扫描记录" : "已建立扫描基线")
                    .font(.system(size: 17, weight: .semibold))
                if let entry = entries.first {
                    Text(Self.timestamp.string(from: entry.scannedAt))
                        .foregroundStyle(PoolInk.muted)
                }
            }
            if let entry = entries.first {
                HStack(spacing: 10) {
                    statistic("已索引容量", Fmt.bytes(entry.totalBytes))
                    PoolInk.rule.frame(width: 1, height: 34)
                    statistic("文件", Fmt.count(entry.fileCount))
                    PoolInk.rule.frame(width: 1, height: 34)
                    statistic("文件夹", Fmt.count(entry.folderCount))
                }
                .frame(maxWidth: 510).padding(.vertical, 6)
                Text("按相同范围和深度再同步一次，即可对比变化。")
                    .foregroundStyle(PoolInk.muted)
            } else {
                Text("连接原硬盘并同步，建立扫描基线。").foregroundStyle(PoolInk.muted)
            }
        }
        .monospacedDigit().multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, minHeight: 248)
    }

    private func statistic(_ label: String, _ number: String) -> some View {
        VStack(spacing: 5) {
            Text(number).font(.system(size: 18, weight: .semibold, design: .rounded))
                .lineLimit(1).minimumScaleFactor(0.75)
            Text(label).foregroundStyle(PoolInk.muted)
        }.frame(maxWidth: .infinity)
    }

    private func summary(_ index: Int) -> some View {
        let change = delta(index, directory)
        return HStack(spacing: 26) {
            VStack(alignment: .leading, spacing: 6) {
                title(directory, selected: true)
                    .font(.system(size: 13, weight: .semibold))
                    .help(directory ?? volume.displayName)
                HStack(spacing: 8) {
                    Text(change == nil ? "无法比较" : changeText(change))
                        .font(.system(size: 27, weight: .semibold, design: .rounded))
                        .foregroundStyle(change == nil ? PoolInk.muted : Color.primary)
                        .lineLimit(1).minimumScaleFactor(0.72)
                    if let change, change != 0 {
                        Image(systemName: change > 0 ? "arrow.up.right" : "arrow.down.right")
                            .font(.system(size: 12, weight: .bold))
                            .frame(width: 23, height: 23).foregroundStyle(hue(change))
                            .background(Circle().fill(hue(change).opacity(0.12)))
                            .accessibilityHidden(true)
                    }
                }
                if showsMatrix && entries.count > 2 {
                    HStack(spacing: 8) {
                        Text(size(index - 1, directory)).foregroundStyle(PoolInk.muted)
                        Image(systemName: "arrow.right").font(.system(size: 10, weight: .medium)).foregroundStyle(PoolInk.muted)
                        Text(size(index, directory)).fontWeight(.medium)
                    }
                    .lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            .help(exactSizes(index, directory))
            .monospacedDigit().frame(minWidth: 195, maxWidth: .infinity, alignment: .leading)
            HistoryTrace(values: entries.map { value($0, directory) }, dates: entries.map(\.scannedAt),
                         selected: index, tint: change == nil || change == 0 ? PoolInk.accent : hue(change))
                .frame(minWidth: 205, maxWidth: 420)
        }
        .padding(.horizontal, 6).padding(.vertical, 3)
    }

    private func title(_ name: String?, selected: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: name == nil ? "square.stack.3d.up.fill" : "folder.fill")
                .font(.system(size: 13)).frame(width: 16)
                .foregroundStyle(selected ? PoolInk.focus : name == nil ? PoolInk.muted : PoolInk.folder)
                .accessibilityHidden(true)
            Text(name ?? "索引合计").lineLimit(1).truncationMode(.middle)
        }
    }

    private func controls(_ index: Int) -> some View {
        HStack(spacing: 8) {
            if entries.count > 2 {
                ControlGroup {
                    Button { selection = entries[index - 1].id } label: {
                        Label("上一次", systemImage: "chevron.left")
                    }
                    .disabled(index == 1).help("比较更早的两次扫描")
                    Button { selection = entries[index + 1].id } label: {
                        Label("下一次", systemImage: "chevron.right")
                    }
                    .disabled(index == entries.count - 1).help("比较更晚的两次扫描")
                }
                .labelStyle(.iconOnly).fixedSize()
            }
            let period = labels(index)
            HStack(spacing: 7) {
                Text(period.before).foregroundStyle(PoolInk.muted)
                Image(systemName: "arrow.right").font(.system(size: 10)).foregroundStyle(PoolInk.muted)
                Text(period.after)
            }
            .font(.system(size: 11.5, weight: .medium)).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.8).help(interval(index))
            .accessibilityElement(children: .ignore).accessibilityLabel(interval(index))
            Spacer(minLength: 0)
            if entries.count > 2 {
                if index != entries.count - 1 {
                    Button("最新") { selection = nil }
                        .help("回到最近两次扫描")
                }
                Picker("比较方式", selection: $showsMatrix) {
                    Text("两次对比").tag(false)
                    Text("全部变化").tag(true)
                }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
            }
            Button { showsGuide.toggle() } label: {
                Image(systemName: "questionmark.circle").font(.system(size: 13)).foregroundStyle(PoolInk.muted)
                    .frame(width: 22, height: 22).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel("扫描对比说明").help("查看统计范围和缺测说明")
            .popover(isPresented: $showsGuide, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 9) {
                    Text("扫描对比").font(.headline)
                    Text("按名称对比两次扫描中容量排名前 \(ScanHistoryEntry.directoryLimit) 的一级目录。索引合计包含所有已索引项目。")
                    Text("改名或未记录时显示「缺测」，不计为零。更改扫描范围或深度后重新建立基线。")
                    if showsMatrix && entries.count > 2 {
                        Text("每列与上一次扫描比较，最新在左。「+」表示增长，「−」表示减少，短横线表示不变。点击格子查看详情。")
                    } else {
                        Text("按变化量从大到小排列。点击目录查看趋势，将指针停在行上可查看精确字节数。")
                    }
                }
                .font(.system(size: 12)).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                .frame(width: 252, alignment: .leading).padding(16)
            }
        }
        .controlSize(.small)
    }

    private func comparison(_ index: Int, rows: [String]) -> some View {
        // 保留选中目录，其他仅列出这两次记录过的目录。按变化量排序，缺测项放在末尾。
        let visible = rows.filter {
            $0 == directory || entries[index - 1].directories?[$0] != nil || entries[index].directories?[$0] != nil
        }.sorted {
            let a = delta(index, $0).map(abs) ?? -1, b = delta(index, $1).map(abs) ?? -1
            return a == b ? $0 < $1 : a > b
        }
        // 缺测与变化项始终可见。同一目录切换到无变化的区间时自动展开。
        let changed = visible.filter { delta(index, $0) != 0 }
        let unchanged = visible.filter { delta(index, $0) == 0 }
        return VStack(spacing: 2) {
            HStack(spacing: 10) {
                Text("一级目录").frame(maxWidth: .infinity, alignment: .leading)
                Text("上次").frame(width: 96, alignment: .trailing)
                Text("本次").frame(width: 96, alignment: .trailing)
                Text("变化").frame(width: 104, alignment: .trailing).padding(.trailing, 8)
            }
            .font(.system(size: 11, weight: .medium)).foregroundStyle(PoolInk.muted)
            .padding(.horizontal, 10).frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 6).fill(PoolInk.panel))
            row(index, nil)
            ForEach(changed, id: \.self) { name in row(index, name) }
            if !unchanged.isEmpty {
                Button {
                    if showsUnchanged, let directory, unchanged.contains(directory) { self.directory = nil }
                    showsUnchanged.toggle()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: showsUnchanged ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10, weight: .medium)).frame(width: 16)
                        Text("\(unchanged.count) 个目录无变化")
                        Spacer()
                    }
                    .foregroundStyle(PoolInk.muted)
                    .padding(.horizontal, 10).frame(height: 32).contentShape(Rectangle())
                }
                .buttonStyle(HistoryButtonStyle())
                .accessibilityValue(showsUnchanged ? "已展开" : "已折叠")
                if showsUnchanged {
                    ForEach(unchanged, id: \.self) { name in row(index, name) }
                }
            }
        }
        .onChange(of: index, initial: true) { _, _ in
            if let directory, unchanged.contains(directory) { showsUnchanged = true }
        }
    }

    private func row(_ index: Int, _ name: String?) -> some View {
        let active = directory == name
        return Button {
            directory = name
        } label: {
            HStack(spacing: 10) {
                title(name, selected: active)
                    .fontWeight(active || name == nil ? .semibold : .regular)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(size(index - 1, name)).foregroundStyle(PoolInk.muted)
                    .frame(width: 96, alignment: .trailing)
                Text(size(index, name)).fontWeight(active ? .semibold : .medium)
                    .frame(width: 96, alignment: .trailing)
                changeLabel(delta(index, name)).frame(width: 112, alignment: .trailing)
            }
            .lineLimit(1).minimumScaleFactor(0.8).monospacedDigit()
            .padding(.horizontal, 10).frame(height: 35)
            .background(RoundedRectangle(cornerRadius: 7).fill(PoolInk.focus.opacity(active ? 0.09 : 0)))
            .overlay(alignment: .leading) {
                if active { Capsule().fill(PoolInk.accent).frame(width: 3, height: 17) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(HistoryButtonStyle())
        .accessibilityAddTraits(active ? .isSelected : [])
        .help("\(name ?? "索引合计") · \(exactSizes(index, name))")
    }

    private func changeLabel(_ change: Int64?) -> some View {
        let changed = (change ?? 0) != 0
        return Text(change == 0 ? "—" : changeText(change))
            .accessibilityLabel(changeText(change))
            .font(.system(size: 12, weight: changed ? .semibold : .regular))
            .foregroundStyle(hue(change))
            .padding(.horizontal, 8).frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 6).fill(hue(change).opacity(changed ? 0.10 : 0)))
    }

    private func matrix(_ index: Int, rows: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 5) {
                    Label("最新在左", systemImage: "arrow.left")
                        .font(.caption).foregroundStyle(PoolInk.muted).frame(height: 34)
                    title(nil, selected: directory == nil).fontWeight(.medium).frame(height: 28)
                    ForEach(rows, id: \.self) { name in
                        title(name, selected: directory == name).frame(height: 28)
                            .foregroundStyle(directory == name ? PoolInk.focus : Color.primary).help(name)
                    }
                }
                .frame(width: 145, alignment: .leading)
                ScrollViewReader { reader in
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 5) {
                            ForEach((1..<entries.count).reversed(), id: \.self) { column in
                                VStack(spacing: 5) {
                                    let date = entries[column].scannedAt
                                    Text(date.formatted(.dateTime.month(.twoDigits).day()) + "\n" +
                                         date.formatted(.dateTime.hour().minute().second()))
                                        .multilineTextAlignment(.center).font(.caption).monospacedDigit()
                                        .fontWeight(column == index ? .semibold : .regular)
                                        .frame(height: 34).foregroundStyle(column == index ? PoolInk.focus : PoolInk.muted)
                                        .help(interval(column))
                                    cell(column, nil, index)
                                    ForEach(rows, id: \.self) { name in cell(column, name, index) }
                                }
                                .containerRelativeFrame(.horizontal) { width, _ in
                                    max(104, (width + 5) / CGFloat(entries.count - 1) - 5)
                                }
                                .id(column)
                            }
                        }.padding(.bottom, 8)
                    }
                    .onChange(of: index, initial: true) { _, next in reader.scrollTo(next) }
                }
            }
        }
    }

    private func cell(_ column: Int, _ name: String?, _ index: Int) -> some View {
        let active = index == column && name == directory
        let context = "\(name ?? "索引合计") · \(interval(column))"
        let detail = "\(size(column - 1, name)) → \(size(column, name))"
        return Button {
            directory = name
            selection = entries[column].id
        } label: {
            badge(column, name, active: active)
        }
        .buttonStyle(HistoryButtonStyle())
        .accessibilityLabel("\(context)，\(detail)，\(changeText(delta(column, name)))")
        .accessibilityAddTraits(active ? .isSelected : [])
        .help("\(context)\n\(exactSizes(column, name)) · \(changeText(delta(column, name)))")
    }

    private func badge(_ column: Int, _ name: String?, active: Bool) -> some View {
        let change = delta(column, name)
        let base = value(entries[column - 1], name) ?? 0
        let fraction = Double(abs(change ?? 0)) / max(1, Double(base))
        let shape = RoundedRectangle(cornerRadius: 6)
        return Text(change == 0 ? "—" : changeText(change)).font(.system(size: 11.5, weight: .medium)).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.75).frame(maxWidth: .infinity).frame(height: 28)
            .foregroundStyle(change == 0 ? PoolInk.secondary : change == nil ? PoolInk.muted : Color.primary)
            .background(shape.fill(hue(change).opacity((change ?? 0) == 0 ? 0.05 : min(0.32, 0.11 + fraction))))
            .overlay(shape.strokeBorder(active ? PoolInk.focus : .clear, lineWidth: 1.5))
            .contentShape(Rectangle())
    }

}

private struct HistoryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Feedback(configuration: configuration)
    }

    private struct Feedback: View {
        let configuration: ButtonStyle.Configuration
        @State private var hovered = false

        var body: some View {
            configuration.label
                .background(RoundedRectangle(cornerRadius: 7)
                    .fill(PoolInk.focus.opacity(configuration.isPressed ? 0.12 : hovered ? 0.055 : 0)))
                .onHover { hovered = $0 }
        }
    }
}

/// 等距排列扫描序号。仅当相邻两次都有记录时才连接和填充。
private struct HistoryTrace: View {
    let values: [Int64?]
    let dates: [Date]
    let selected: Int
    let tint: Color
    @State private var hover: Int?
    private let inset: CGFloat = 8

    var body: some View {
        let known = values.compactMap { $0 }
        VStack(spacing: 5) {
            if let low = known.min(), let high = known.max() {
                GeometryReader { geo in
                    Canvas { context, size in
                        draw(&context, size: size, low: low, high: high)
                    }
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let point):
                            let ratio = (point.x - inset) / max(1, geo.size.width - 2 * inset)
                            let next = Int((max(0, min(1, ratio)) * CGFloat(values.count - 1)).rounded())
                            if next != hover { hover = next }
                        case .ended: hover = nil
                        }
                    }
                }
                .frame(height: 65)
                HStack {
                    if let hover, values.indices.contains(hover) {
                        Text(dates[hover].formatted(.dateTime.year().month(.twoDigits).day().hour().minute().second()))
                        Spacer(minLength: 4)
                        Text(values[hover].map(Fmt.bytes) ?? "缺测").fontWeight(.semibold).foregroundStyle(tint)
                    } else {
                        Text("最早")
                        Spacer()
                        Text("最新")
                    }
                }
                .frame(height: 15).lineLimit(1).minimumScaleFactor(0.8)
                .font(.system(size: 11)).monospacedDigit().foregroundStyle(PoolInk.muted)
            } else {
                Text("暂无该目录的容量记录").frame(height: 85).foregroundStyle(PoolInk.muted)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("历次已索引容量")
        .accessibilityValue(values.map { $0.map(Fmt.bytes) ?? "缺测" }.joined(separator: "，"))
    }

    private func draw(_ context: inout GraphicsContext, size: CGSize, low: Int64, high: Int64) {
        let width = max(0, size.width - inset * 2)
        let height = max(0, size.height - inset * 2)
        let step = width / CGFloat(max(1, values.count - 1))
        let bottom = inset + height
        for fraction: CGFloat in [0, 0.5, 1] {
            let y = inset + fraction * height
            var rule = Path()
            rule.move(to: CGPoint(x: inset, y: y))
            rule.addLine(to: CGPoint(x: inset + width, y: y))
            context.stroke(rule, with: .color(PoolInk.rule), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
        }
        let points: [CGPoint?] = values.enumerated().map { index, value in
            guard let value else { return nil }
            let ratio = high > low ? CGFloat(value - low) / CGFloat(high - low) : 0.5
            return CGPoint(x: inset + CGFloat(index) * step, y: bottom - ratio * height)
        }
        for i in 1..<points.count {
            guard let a = points[i - 1], let b = points[i] else { continue }
            let active = i == selected
            let color = active ? tint : PoolInk.secondary
            var line = Path()
            line.move(to: a)
            line.addLine(to: b)
            var area = line
            area.addLine(to: CGPoint(x: b.x, y: size.height))
            area.addLine(to: CGPoint(x: a.x, y: size.height))
            area.closeSubpath()
            let gradient = Gradient(colors: [color.opacity(active ? 0.21 : 0.11), color.opacity(0.01)])
            context.fill(area, with: .linearGradient(gradient, startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            context.stroke(line, with: .color(color.opacity(active ? 1 : 0.65)),
                           style: StrokeStyle(lineWidth: active ? 2.4 : 1.6, lineCap: .round))
        }
        if let hover, points.indices.contains(hover) {
            let x = inset + step * CGFloat(hover)
            var guide = Path()
            guide.move(to: CGPoint(x: x, y: 0))
            guide.addLine(to: CGPoint(x: x, y: size.height))
            context.stroke(guide, with: .color(tint.opacity(0.45)), lineWidth: 1)
        }
        for (i, point) in points.enumerated() {
            guard let point else { continue }
            let active = i == selected || i == selected - 1
            let guided = i == hover
            let color = active || guided ? tint : PoolInk.secondary
            func circle(_ radius: CGFloat) -> Path {
                Path(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2))
            }
            if guided || i == selected { context.fill(circle(7.5), with: .color(color.opacity(0.14))) }
            let radius: CGFloat = active || guided ? 3.7 : 2.2
            context.fill(circle(radius + 1.2), with: .color(PoolInk.surface))
            context.fill(circle(radius), with: .color(color))
            if i == selected - 1 && !guided { context.fill(circle(2), with: .color(PoolInk.surface)) }
        }
    }
}
