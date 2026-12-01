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
                        card("rectangle.split.3x1.fill", "三种视图", "分栏 / 列表 / 图标")
                        card("magnifyingglass", "跨盘搜索", "硬盘池搜全部盘")
                        card("tablecells", "一键导出", "xlsx · csv · json · md · txt")
                        card("shippingbox", "换电脑搬家", ".cyan 双击导入")
                        card("arrow.down.circle", "检查更新", "关于 → 检查更新")
                        card("lock.shield", "只读承诺", "不联网，数据不出本机")
                    }
                }

                // 底部
                VStack(alignment: .leading, spacing: 5) {
                    Divider()
                    HStack(spacing: 6) {
                        Image(systemName: "envelope")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                        Text("有问题：finalcut@agent.qq.com")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Text("完整说明见项目里的 USAGE.md")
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
