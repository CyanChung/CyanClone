import SwiftUI

/// 轻量卡片和列表共用详情。弹出时才加载这一份索引的一级排行。
struct PoolDetailsButton: View {
    let source: PoolSource
    let layout: PoolLayout
    @State private var showing = false

    var body: some View {
        Button { showing.toggle() } label: {
            HStack(spacing: 5) {
                Image(systemName: "info.circle").font(.system(size: 13))
                if layout != .list { Text("详情").font(.system(size: 12)) }
            }
            .padding(.horizontal, layout == .list ? 6 : 5)
            .frame(height: 27)
        }
        .buttonStyle(PoolActionStyle())
        .accessibilityLabel("查看\(source.volume.displayName)的详情")
        .help("查看扫描时间、路径、空间与一级项目")
        .popover(isPresented: $showing) {
            PoolSourceDetails(source: source, layout: layout)
                .id(ObjectIdentifier(source.volume.root))
        }
        .onDisappear { showing = false }
    }
}

struct PoolSourceDetails: View {
    let source: PoolSource
    let layout: PoolLayout
    @Environment(\.dismiss) private var dismiss
    @AppStorage("PoolShowsRanking") private var showRanking = false
    private var volume: Volume { source.volume }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 11) {
                PoolSourceArt(volume: volume, online: source.online).frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 4) {
                    Text(volume.displayName).font(.system(size: 15, weight: .semibold))
                        .lineLimit(2).truncationMode(.middle).help(volume.displayName)
                    HStack(spacing: 7) {
                        PoolStatus(source: source)
                        if volume.root.partial {
                            Text("部分索引").foregroundStyle(PoolInk.warning)
                        }
                    }
                }
                Spacer(minLength: 1)
                Button { dismiss() } label: {
                    Image(systemName: "xmark").frame(width: 23, height: 23)
                }.buttonStyle(PoolActionStyle(kind: .neutral)).accessibilityLabel("关闭详情")
            }
            Divider()
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                if volume.hasCustomName { field("原名", volume.name) }
                if volume.isDevice && !volume.deviceSummary.isEmpty { field("设备", volume.deviceSummary) }
                field("路径", volume.path)
                field("扫描", "\(volume.scannedText)   ·   深度 \(volume.depthText)")
                if let space = source.space {
                    field("已用", "\(Fmt.bytes(space.used)) / \(Fmt.bytes(space.capacity))   ·   \(space.usageText)",
                          warning: space.isLow)
                } else if let capacity = volume.capacityText {
                    field("容量", "\(capacity)   ·   余量未知")
                }
                field("项目", "\(Fmt.count(volume.fileCount)) 个文件   ·   \(Fmt.count(volume.folderCount)) 个文件夹")
                    .help("共 \(Fmt.count(volume.itemCount)) 项")
            }
            Divider()
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .firstTextBaseline) {
                    Text("已索引").foregroundStyle(PoolInk.muted)
                    Text(Fmt.bytes(volume.totalBytes))
                        .font(.system(size: 16, weight: .semibold, design: .rounded))
                    Spacer()
                    Text("一级项目排行").font(.system(size: 11)).foregroundStyle(PoolInk.secondary)
                }
                DriveContents(volume: volume, bubbles: false, beforeOpen: { dismiss() })
                    .frame(height: 78)
            }
            if layout == .cards {
                Divider()
                Toggle(isOn: $showRanking) {
                    Text("在所有卡片显示排行")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch).controlSize(.small)
            }
        }
        .font(.system(size: 12))
        .padding(18).frame(width: 356)
    }

    private func field(_ key: String, _ value: String, warning: Bool = false) -> some View {
        GridRow(alignment: .firstTextBaseline) {
            Text(key).foregroundStyle(PoolInk.muted).fixedSize()
            Text(value).foregroundStyle(warning ? PoolInk.warning : .primary)
                .monospacedDigit().lineLimit(2).truncationMode(.middle).help(value).textSelection(.enabled)
        }
    }
}
