import SwiftUI

struct InspectorView: View {
    @EnvironmentObject var lib: LibraryStore

    private var node: Node? { lib.selectedNode ?? lib.currentFolder }

    var body: some View {
        ScrollView {
            if lib.hasMultiSelection {
                MultiSelectionView(nodes: lib.selectedNodes)
            } else if let node {
                singleInfo(node)
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 26, weight: .ultraLight))
                        .foregroundStyle(.quaternary)
                    Text("选中一项以查看信息")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 60)
            }
        }
        .background(.regularMaterial)
        // 被深度截断的文件夹：选中时后台实测一次真实大小
        .task(id: taskKey) {
            if lib.hasMultiSelection {
                await lib.measureSelection()
            } else if let node {
                await lib.ensureExactSize(for: node)
            }
        }
    }

    private enum MeasurementKey: Equatable {
        case selection(Int)
        case node(ObjectIdentifier?)
    }

    private var taskKey: MeasurementKey {
        if lib.hasMultiSelection { return .selection(lib.selectionRevision) }
        return .node(node.map(ObjectIdentifier.init))
    }

    // MARK: - 单项

    @ViewBuilder
    private func singleInfo(_ node: Node) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 10) {
                Image(nsImage: IconProvider.shared.icon(for: node))
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 64, height: 64)
                    .shadow(color: .black.opacity(0.18), radius: 4, y: 2)

                Text(node.name)
                    .font(.system(size: 14, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 18)
            .padding(.bottom, 16)

            Divider()

            VStack(spacing: 9) {
                InfoRow(label: "种类", value: node.kindName)
                InfoRow(label: "大小", value: sizeText(for: node))
                if node.isFolder {
                    InfoRow(label: "包含", value: countText(for: node))
                }
                InfoRow(label: "修改时间", value: Fmt.date(node))
                InfoRow(label: "层级", value: depthText(for: node))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            Divider()

            VStack(alignment: .leading, spacing: 5) {
                Text("位置")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Text(lib.pathText(for: node))
                    .font(.system(size: 11))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            if node.truncated && node.isFolder {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 10))
                    Text("已到索引深度（\(indexedDepth) 级），此项内部未展开。")
                        .font(.system(size: 10.5))
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .padding(.bottom, 12)
            }

            VStack(spacing: 8) {
                Button {
                    lib.copyPath(node)
                } label: {
                    Label("复制路径", systemImage: "doc.on.doc")
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.regular)

                Button {
                    lib.revealInFinder(node)
                } label: {
                    Label("在 Finder 中显示", systemImage: "arrow.up.forward.app")
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.regular)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 18)
        }
    }

    private func sizeText(for node: Node) -> String {
        if node.kind == .symlink { return "--" }
        if node.total < 0 { return "未能读取" }

        // 索引里被深度截断的文件夹：换成后台实测的真实大小（见上方 .task）
        if node.isFolder, node.partial, lib.measurement(for: node) != nil {
            return lib.sizeString(for: node)
        }

        guard node.total > 0 else {
            return node.isFolder ? "--" : Fmt.bytes(max(0, node.size))
        }
        let base = Fmt.bytes(node.total)
        return node.isFolder && node.partial ? "≥ \(base)" : base
    }

    private func countText(for node: Node) -> String {
        // 没展开的文件夹：用实测到的真实条目数（子孙全算），标明"未展开"
        if node.truncated {
            if let m = lib.measurement(for: node) {
                return "\(m.complete ? "" : "≥ ")\(Fmt.count(m.items)) 项（未展开）"
            }
            return "未索引（深度上限）"
        }
        return "\(Fmt.count(node.childCount)) 项"
    }

    /// 当前这块盘扫描时用的深度，用于提示文案
    private var indexedDepth: Int {
        lib.selectedVolume?.maxDepth ?? lib.defaultDepth
    }

    private func depthText(for node: Node) -> String {
        let depth = lib.chainNames(for: node).count
        if depth == 0 { return "硬盘根目录" }
        return depth == 1 ? "一级" : "第 \(depth) 级"
    }
}

// MARK: - 多选时的简介

private struct MultiSelectionView: View {
    @EnvironmentObject var lib: LibraryStore

    let nodes: [Node]

    private func kindText(folders: Int) -> String {
        let files = nodes.count - folders
        var parts: [String] = []
        if folders > 0 { parts.append("\(Fmt.count(folders)) 个文件夹") }
        if files > 0 { parts.append("\(Fmt.count(files)) 个文件") }
        return parts.joined(separator: "、")
    }

    var body: some View {
        let measured = lib.selectionDetails

        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 10) {
                ZStack(alignment: .bottomTrailing) {
                    Image(nsImage: IconProvider.shared.icon(for: nodes[0]))
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 64, height: 64)
                        .shadow(color: .black.opacity(0.18), radius: 4, y: 2)

                    Text("\(nodes.count)")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(minWidth: 18, minHeight: 18)
                        .padding(.horizontal, 3)
                        .background(Capsule().fill(Color.accentColor))
                        .overlay(Capsule().stroke(.background, lineWidth: 1.5))
                        .offset(x: 6, y: 4)
                }

                Text("已选 \(Fmt.count(nodes.count)) 个项目")
                    .font(.system(size: 14, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 18)
            .padding(.bottom, 16)

            Divider()

            VStack(spacing: 9) {
                InfoRow(label: "种类", value: kindText(folders: measured.folderCount))
                InfoRow(label: "合计大小", value: sizeText(measured))
                InfoRow(label: "平均", value: Fmt.bytes(nodes.isEmpty ? 0 : measured.bytes / Int64(nodes.count)))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            Divider()

            VStack(alignment: .leading, spacing: 5) {
                Text("位置")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Text(measured.commonParent.map { lib.pathText(for: $0) } ?? "分别位于不同文件夹")
                    .font(.system(size: 11))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                if measured.pending {
                    Text("正在实测未展开的文件夹…")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            VStack(spacing: 8) {
                Button {
                    lib.copyPaths(nodes)
                } label: {
                    Label("复制 \(nodes.count) 条路径", systemImage: "doc.on.doc")
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.regular)

                Button {
                    lib.clearSelection()
                } label: {
                    Label("取消选择", systemImage: "xmark.circle")
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.regular)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 18)
        }
    }

    private func sizeText(_ measured: LibraryStore.SelectionDetails) -> String {
        if measured.pending {
            return measured.bytes > 0 ? "≥ \(Fmt.bytes(measured.bytes))" : "计算中…"
        }
        return Fmt.bytes(measured.bytes)
    }
}

// MARK: - 简介里的一行

private struct InfoRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .frame(width: 62, alignment: .trailing)
            Text(value)
                .font(.system(size: 11.5))
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
    }
}
