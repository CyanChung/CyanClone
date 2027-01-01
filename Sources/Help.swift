import SwiftUI
import AppKit

// MARK: - 帮助窗口（图示化）

enum HelpPanel {
    private static var window: NSWindow?

    @MainActor
    static func show() {
        if window == nil { window = makeWindow() }
        window?.center()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @MainActor
    private static func makeWindow() -> NSWindow {
        let size = NSSize(width: 600, height: 560)
        let hosting = NSHostingView(rootView: HelpView())
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: [.titled, .closable, .resizable],
                         backing: .buffered,
                         defer: false)
        w.title = "Cyan Clone 帮助"
        w.isReleasedWhenClosed = false
        w.backgroundColor = .windowBackgroundColor
        w.contentView = hosting
        w.contentMinSize = NSSize(width: 520, height: 430)
        return w
    }
}

private struct HelpView: View {
    private let cols = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                // 头部
                VStack(alignment: .leading, spacing: 5) {
                    Text("Cyan Clone 帮助")
                        .font(.system(size: 20, weight: .semibold))
                    Text("把移动硬盘的「目录壳」索引到本机，拔了盘也能像 Finder 一样翻。")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }

                // 快速上手：三步图示
                VStack(alignment: .leading, spacing: 12) {
                    Text("快速上手").font(.system(size: 13, weight: .semibold))
                    Text("首次打开时选择 .cclibrary 的存放位置。如有旧版索引，勾选迁移即可带上扫描历史。原索引会保留。")
                        .font(.callout).foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        step("plus.circle.fill", "选盘", "＋ 或 ⌘O")
                        arrow
                        step("arrow.triangle.2.circlepath", "扫描", "只读目录")
                        arrow
                        step("square.grid.2x2.fill", "浏览", "拔盘也能翻")
                    }
                }

                // 功能一览：图标卡片
                VStack(alignment: .leading, spacing: 10) {
                    Text("功能一览").font(.system(size: 13, weight: .semibold))
                    LazyVGrid(columns: cols, spacing: 10) {
                        card("rectangle.split.3x1.fill", "目录浏览", "分栏 / 列表 / 图标")
                        card("rectangle.dashed", "分栏多选", "上下拖选，按住 ⌘ 拖动加选")
                        card("externaldrive.fill", "硬盘概览", "按状态筛选，切换卡片、列表和气泡")
                        card("arrow.left.arrow.right", "快速切盘", "⌘K 找盘，⌘↩ 从根目录打开")
                        card("square.grid.3x3.fill", "空间地图与层级环图", "双击进入，← → 切换环图层级")
                        card("chart.line.uptrend.xyaxis", "扫描变化", "比较最近 24 次同范围扫描")
                        card("magnifyingglass", "跨盘搜索", "⌘[ / ⌘] 翻页，打开后 ⌘[ 返回")
                        card("tablecells", "一键导出", "xlsx · csv · json · md · txt")
                        card("shippingbox", "换电脑搬家", ".cyan 双击导入")
                        card("externaldrive", "本机工作库", "⇧⌘O 打开已有 .cclibrary")
                        card("externaldrive.badge.plus", "备份工作库", "文件菜单可备份当前索引和扫描历史")
                        if !IndexStorage.isTrial {
                            card("arrow.down.circle", "检查更新", "关于 → 检查更新")
                        }
                        card("lock.shield", "只读扫描", "索引留在本机，不复制文件内容")
                    }
                }

                // 底部
                VStack(alignment: .leading, spacing: 5) {
                    Divider()
                    Link(destination: ProjectLinks.issues) {
                        Label("在 GitHub 反馈问题", systemImage: "bubble.left")
                            .font(.system(size: 11))
                    }
                    Text("反馈页公开可见，请勿附上工作库、索引或含有私人路径的截图。")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(26)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var arrow: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(.quaternary)
    }

    private func step(_ icon: String, _ title: String, _ sub: String) -> some View {
        VStack(spacing: 7) {
            ZStack {
                Circle()
                    .fill(Color.accentColor.opacity(0.14))
                    .frame(width: 46, height: 46)
                Image(systemName: icon)
                    .font(.system(size: 19))
                    .foregroundStyle(Color.accentColor)
            }
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
            Text(sub)
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity)
    }

    private func card(_ icon: String, _ title: String, _ sub: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 16))
                .foregroundStyle(Color.accentColor)
                .frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                Text(sub)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
    }
}
