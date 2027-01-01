import SwiftUI
import AppKit

private enum SidebarDestination: Hashable {
    case pool
    case volume(Volume.ID)
}

struct SidebarView: View {
    @EnvironmentObject var lib: LibraryStore

    // 硬盘池也参与原生列表选择。保留上次浏览的盘和路径，只高亮当前页面。
    private var selectionBinding: Binding<SidebarDestination?> {
        Binding(
            get: {
                if lib.screen == .pool { return .pool }
                return lib.selectedVolumeID.map(SidebarDestination.volume)
            },
            set: { destination in
                switch destination {
                case .pool: lib.showPool()
                case .volume(let id): lib.selectVolume(id)
                case nil: break
                }
            }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            List(selection: selectionBinding) {
                Section {
                    Button { lib.showPool() } label: {
                        SidebarPoolLabel(count: lib.volumes.count, selected: lib.screen == .pool)
                    }
                    .buttonStyle(.plain)
                    .tag(SidebarDestination.pool)
                    .accessibilityLabel("硬盘池，共 \(lib.volumes.count) 份索引")
                }

                Section {
                    ForEach(lib.volumes) { volume in
                        let online = lib.isMounted(volume)
                        SidebarVolumeLabel(volume: volume, online: online,
                                           selected: lib.screen == .browser && lib.selectedVolumeID == volume.id)
                            .tag(SidebarDestination.volume(volume.id))
                            .contextMenu {
                                DriveActions(source: PoolSource(volume: volume, online: online))
                            }
                    }
                    if lib.volumes.isEmpty {
                        Text("还没有硬盘")
                            .font(.system(size: 12)).foregroundStyle(PoolInk.muted)
                            .selectionDisabled()
                    }
                } header: {
                    HStack {
                        Text("已索引")
                        if !lib.volumes.isEmpty {
                            Button {
                                lib.showingDriveSwitcher = true
                            } label: {
                                Image(systemName: "magnifyingglass")
                                    .font(.system(size: 11, weight: .semibold))
                                    .frame(width: 21, height: 18)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(!lib.canSwitchDrives)
                            .help("快速切换硬盘（⌘K）")
                            .accessibilityLabel("快速切换硬盘")
                        }
                        Spacer(minLength: 4)
                        if !lib.volumes.isEmpty { Text("项目数") }
                    }
                    .padding(.leading, 2).padding(.trailing, 14)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(PoolInk.muted)
                }

                let unindexed = lib.mountedUnindexed
                if !unindexed.isEmpty {
                    Section {
                        ForEach(unindexed) { item in
                            Button { lib.startScan(url: item.url) } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "externaldrive.badge.plus")
                                        .font(.system(size: 14)).frame(width: 18)
                                        .foregroundStyle(PoolInk.secondary)
                                    Text(item.name)
                                        .font(.system(size: 13, weight: .medium))
                                        .lineLimit(1).truncationMode(.middle)
                                        .foregroundStyle(SidebarInk.title)
                                    Spacer(minLength: 2)
                                    Text("扫描")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(PoolInk.focus)
                                }
                                .frame(minHeight: 25).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .selectionDisabled()
                            .help("扫描 \(item.name)\n\(item.url.path)")
                        }
                    } header: {
                        Text("已挂载 · 未索引")
                            .padding(.leading, 2)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(PoolInk.muted)
                    }
                }

                Section {
                    Button { lib.chooseVolumesToScan() } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "plus.circle").frame(width: 18)
                            Text("添加硬盘…")
                        }
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(PoolInk.focus)
                        .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .selectionDisabled()
                }
            }
            .listStyle(.sidebar)
            .environment(\.defaultMinListRowHeight, 28)

            Divider().opacity(0.5)
            BrandFooter()
        }
    }
}

private enum SidebarInk {
    // 默认的侧栏前景色在非活跃窗口中过淡，尤其是离线索引仍然可用时。
    static let title = PoolInk.ink(0x252B33, 0xE7EAF0)
    static let number = PoolInk.ink(0x637080, 0xA1ABB9)
}

private struct SidebarPoolLabel: View {
    let count: Int
    let selected: Bool
    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        let emphasized = prominence == .increased
        HStack(spacing: 8) {
            Image(systemName: "circle.grid.2x2.fill")
                .font(.system(size: 13)).frame(width: 18)
                .foregroundStyle(emphasized ? Color.white : PoolInk.accent)
            Text("硬盘池")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(emphasized ? Color.white : SidebarInk.title)
            Spacer(minLength: 4)
            Text(Fmt.count(count))
                .font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit()
                .foregroundStyle(emphasized ? .white : selected ? PoolInk.focus : PoolInk.muted)
                .padding(.horizontal, 7).frame(height: 18)
                .background(Capsule().fill(emphasized ? Color.white.opacity(0.18) : PoolInk.accent.opacity(0.11)))
        }
        .frame(minHeight: 29).contentShape(Rectangle())
    }
}

private struct SidebarVolumeLabel: View {
    let volume: Volume
    let online: Bool
    let selected: Bool
    @Environment(\.backgroundProminence) private var prominence
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let emphasized = prominence == .increased
        let number = Fmt.count(volume.itemCount)
        HStack(spacing: 8) {
            Image(systemName: volume.isDevice ? (online ? "externaldrive.fill" : "externaldrive") :
                                                (online ? "folder.fill" : "folder"))
                .font(.system(size: 14))
                .foregroundStyle(emphasized ? Color.white : online ? PoolInk.accent : SidebarInk.number)
                .frame(width: 18, height: 18)
                .overlay(alignment: .bottomTrailing) {
                    if online {
                        Circle().fill(Color(poolRGB: 0x21C583))
                            .overlay(Circle().strokeBorder(PoolInk.surface, lineWidth: 1))
                            .frame(width: 7, height: 7).offset(x: 2, y: 1)
                    }
                }
                .accessibilityHidden(true)
            Text(volume.displayName)
                .font(.system(size: 13, weight: selected ? .semibold : .regular))
                .foregroundStyle(emphasized ? Color.white : SidebarInk.title)
                .lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(number)
                .font(.system(size: 11, weight: .regular, design: .rounded)).monospacedDigit()
                .foregroundStyle(emphasized ? Color.white : contrast == .increased ? SidebarInk.title : SidebarInk.number)
                .fixedSize()
        }
        .frame(minHeight: 24).contentShape(Rectangle())
        .help(tooltip(number))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(volume.displayName)，\(online ? "在线" : "离线")，\(volume.scope.title)")
        .accessibilityValue("\(number) 项，索引深度 \(volume.depthText)\(volume.root.partial ? "，部分索引" : "")")
        .accessibilityHint(volume.path)
    }

    private func tooltip(_ number: String) -> String {
        var lines = [volume.displayName]
        if volume.hasCustomName { lines.append("原名 \(volume.name)") }
        lines.append("\(online ? "在线" : "离线") · \(volume.scope.title) · \(number) 项 · 深度 \(volume.depthText)")
        if volume.root.partial { lines.append("部分索引，仅统计已读取的项目") }
        if !volume.deviceSummary.isEmpty { lines.append(volume.deviceSummary) }
        lines.append(volume.path)
        return lines.joined(separator: "\n")
    }
}

// MARK: - 侧栏底栏：小 C + 彩蛋

struct BrandFooter: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @State private var motion = BrandMotion(variant:
        BrandVariant(rawValue: UserDefaults.standard.string(forKey: "BrandVariant") ?? "") ?? .star)
    @State private var ticking = false

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    var body: some View {
        GeometryReader { geo in
            TimelineView(.animation(paused: !ticking || phase == .background)) { _ in
                BrandMotionFrame(motion: motion, time: now, width: geo.size.width,
                                 reduceMotion: reduceMotion, tap: tap)
            }
        }
        .frame(height: 64)
        .task(id: motion.clickCount) {
            guard let start = motion.started else { return }
            // 小篆静止时暂停逐帧绘制。下一次点击或离开侧栏会自动取消本次等待。
            do {
                ticking = true
                try await wait(until: start + motion.settledAfter)
                ticking = false
                try await wait(until: start + BrandMotion.fadeStart)
                ticking = true
                try await wait(until: start + BrandMotion.duration)
                motion.finish()
                ticking = false
            } catch { /* 下一次点击已接管播放 */ }
        }
    }

    private func wait(until target: TimeInterval) async throws {
        try await Task.sleep(for: .seconds(max(0, target - now)))
        try Task.checkCancellation()
    }

    private func tap() {
        let others = BrandVariant.allCases.filter { $0 != motion.variant }
        guard let next = others.randomElement() else { return }
        motion.tap(to: next, at: now, reduceMotion: reduceMotion)
        ticking = true
        UserDefaults.standard.set(next.rawValue, forKey: "BrandVariant")
    }
}
