import SwiftUI

/// 图和列表共用同一选中项目。指针在列表上短暂停留只做预览，不改变双击或回车的目标。
struct PoolChartPanel: View {
    let root: PoolSlice
    let title: String
    let metric: PoolMetric
    let rings: Bool
    let focus: PoolChartFocus
    let select: (PoolSlice) -> Void
    let open: (PoolSlice) -> Void
    let up: (() -> Void)?
    let browse: (Node) -> Void

    @FocusState private var focused: Bool
    @State private var hover: PoolSlice.ID?

    private var accent: Color { PoolInk.tint(focus.group, root.children[focus.group]) }
    private var selected: PoolSlice { focus.item }

    var body: some View {
        let events = PoolSelection(select: choose, open: open)
        HStack(spacing: 0) {
            Group {
                if rings {
                    PoolRings(root: root, title: title, metric: metric, focus: focus,
                              rowPreview: hover, up: up, events: events)
                } else {
                    PoolMap(root: root, metric: metric, active: focus.group, rowPreview: hover, events: events)
                }
            }
            .padding(16).frame(maxWidth: .infinity)
            PoolInk.rule.frame(width: 1)
            inspector
                .frame(minWidth: 220, idealWidth: 265, maxWidth: 305)
                .background(PoolInk.panel.opacity(0.85))
        }
        .focusable().focused($focused).focusEffectDisabled()
        .onAppear {
            if !(NSApp.keyWindow?.firstResponder is NSTextView) { focused = true }
        }
        .onChange(of: focus.parent.id) { _, _ in hover = nil }
        .onChange(of: metric) { _, _ in hover = nil }
        .onChange(of: rings) { _, _ in hover = nil }
        .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow], phases: [.down, .repeat]) { key in
            guard key.modifiers.isDisjoint(with: [.command, .control, .option, .shift]) else { return .ignored }
            switch key.key {
            case .upArrow: choose(focus.sibling(-1))
            case .downArrow: choose(focus.sibling(1))
            case .rightArrow where rings:
                if let child = selected.children.first { choose(child) }
            case .leftArrow where rings:
                if focus.nested { choose(focus.parent) }
            default: return .ignored
            }
            return .handled
        }
        .onKeyPress(.return) {
            open(selected)
            return .handled
        }
    }

    private func choose(_ item: PoolSlice) {
        focused = true
        hover = nil
        select(item)
    }

    private var inspector: some View {
        VStack(alignment: .leading, spacing: 10) {
            if focus.nested { ancestors }
            summary
            ranking
            actions
        }
        .padding(15)
    }

    private var ancestors: some View {
        Button { choose(focus.parent) } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.left").font(.system(size: 10, weight: .semibold))
                Text(focus.ancestors.map(\.name).joined(separator: " › "))
                    .lineLimit(1).truncationMode(.head)
            }
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 6).frame(height: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(PoolActionStyle())
        .accessibilityLabel("选回上一圈的\(focus.parent.name)")
        .help("选回「\(focus.parent.name)」（←）")
    }

    private var summary: some View {
        let share = selected.share(of: root.value)
        let tint = selected.node == nil ? PoolInk.muted : accent
        let amount = metric.text(selected.value)
        let context = ([title] + focus.ancestors.map(\.name) + [selected.name]).joined(separator: " / ")
        return VStack(spacing: 10) {
            HStack(spacing: 10) {
                Text(share)
                    .font(.system(size: 25, weight: .semibold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.7).layoutPriority(1)
                VStack(alignment: .leading, spacing: 3) {
                    Text(selected.name).font(.system(size: 13, weight: .semibold))
                        .lineLimit(1).truncationMode(.middle)
                    if focus.nested {
                        Text(amount).monospacedDigit().foregroundStyle(PoolInk.muted).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            GeometryReader { geo in
                let fraction = min(1, Double(selected.value) / Double(max(1, root.value)))
                Capsule().fill(PoolInk.rule).overlay(alignment: .leading) {
                    Capsule().fill(tint.gradient).frame(width: geo.size.width * fraction)
                }
            }
            .frame(height: 4)
        }
        .help("\(context)\n\(amount) · 占「\(title)」的 \(share)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(context)，\(amount)，占「\(title)」的 \(share)")
    }

    private var ranking: some View {
        let items = focus.parent.children
        let expandable = rings && items.contains { !$0.children.isEmpty }
        return GeometryReader { geo in
            // 让窄窗口的列表也尽量显示整行，末行文字不会被底部按钮截断。
            let rows = max(1, min(items.count, Int((geo.size.height + 2) / 28)))
            let height = min(38, max(26, floor((geo.size.height + 2) / CGFloat(rows)) - 2))
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            rankingRow(item, index: index, height: height, expandable: expandable)
                                .id(item.id)
                        }
                    }
                }
                .task(id: selected.id) {
                    await Task.yield()
                    if !Task.isCancelled { proxy.scrollTo(selected.id) }
                }
            }
        }
    }

    private func rankingRow(_ item: PoolSlice, index: Int, height: CGFloat, expandable: Bool) -> some View {
        let tint = focus.nested && item.node != nil ? accent : PoolInk.tint(index, item)
        let isSelected = item.id == selected.id
        let amount = metric.text(item.value)
        return HStack(spacing: 0) {
            Button { choose(item) } label: {
                HStack(spacing: 7) {
                    if focus.nested {
                        Image(systemName: item.chartSymbol).foregroundStyle(tint)
                            .font(.system(size: 11)).frame(width: 14)
                    } else {
                        RoundedRectangle(cornerRadius: 2.5).fill(tint.gradient).frame(width: 9, height: 9)
                    }
                    Text(item.name).truncationMode(.middle)
                    Spacer(minLength: 2)
                    Text(amount).monospacedDigit().minimumScaleFactor(0.8).layoutPriority(1)
                        .foregroundStyle(isSelected ? Color.primary : PoolInk.muted)
                }
                .lineLimit(1).fontWeight(isSelected ? .semibold : .regular)
                .padding(.leading, 8).padding(.trailing, expandable ? 2 : 8)
                .frame(height: height).contentShape(Rectangle())
            }
            .buttonStyle(PoolActionStyle(kind: .row))
            .accessibilityLabel("\(item.name)，\(amount)，占「\(title)」的 \(item.share(of: root.value))")
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .help("\(item.name) · \(amount) · \(item.share(of: root.value))")
            .simultaneousGesture(TapGesture(count: 2).onEnded { open(item) })
            if expandable {
                if let child = item.children.first {
                    Button { choose(child) } label: {
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .medium))
                            .frame(width: 24, height: height).contentShape(Rectangle())
                    }
                    .buttonStyle(PoolActionStyle())
                    .help("查看「\(item.name)」的下一圈（→）")
                    .accessibilityLabel("查看\(item.name)的下一圈")
                } else {
                    Color.clear.frame(width: 24, height: height)
                }
            }
        }
        .background(RoundedRectangle(cornerRadius: 8).fill(tint.opacity(isSelected ? 0.14 : 0)))
        .onHover { inside in
            if inside { hover = item.id } else if hover == item.id { hover = nil }
        }
    }

    private var actions: some View {
        let canEnter = selected.node?.isFolder == true && (selected.node?.childCount ?? 0) > 0
        return HStack(spacing: 8) {
            Button { open(selected) } label: {
                Label(canEnter ? "进入此目录" : selected.node == nil ? "浏览全部" : "在目录中查看",
                      systemImage: canEnter ? "arrow.down.right" : "folder")
                    .frame(maxWidth: .infinity).frame(height: 26).contentShape(Rectangle())
            }
            .buttonStyle(PoolActionStyle(kind: .soft))
            if canEnter, let node = selected.node {
                Button { browse(node) } label: {
                    Image(systemName: "folder").frame(width: 26, height: 26)
                }
                .buttonStyle(PoolActionStyle()).help("在目录中查看")
                .accessibilityLabel("在目录中查看\(selected.name)")
            }
        }
    }
}
