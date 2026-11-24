import SwiftUI
import AppKit

// MARK: - 帮助窗口

/// 系统默认的「帮助」要找 Help Book，没有就弹「未找到帮助」。
/// 这里自己做一个内置教程窗口，替代那条死路。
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
        let size = NSSize(width: 580, height: 640)
        let hosting = NSHostingView(rootView: HelpView())
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: [.titled, .closable, .resizable],
                         backing: .buffered,
                         defer: false)
        w.title = "Cyan Clone 帮助"
        w.isReleasedWhenClosed = false
        w.backgroundColor = .windowBackgroundColor
        w.contentView = hosting
        w.contentMinSize = NSSize(width: 480, height: 420)
        return w
    }
}

private struct HelpView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header

                section("快速上手（3 步）", [
                    "1. 点工具栏 ＋（或 ⌘O），选中移动硬盘，点「开始扫描」",
                    "2. 扫完会出现在左侧栏和硬盘池，可以继续加第二块、第三块盘",
                    "3. 以后随时点进来看，不用插盘；想更新就点卡片右上角 ⟳ 同步"
                ])

                section("索引深度（1–8 级）", [
                    "默认 3 级：工具栏 ＋ →「默认扫描深度」可改全局默认",
                    "单块盘：侧栏右键或卡片菜单 →「更改索引深度…」，在弹出面板里选层级",
                    "深度越大记录越全，但大盘扫得更久、索引更大；6 级以上会先提示"
                ])

                section("浏览与搜索", [
                    "分栏 / 列表 / 图标三种视图，双击进文件夹，⌘[ / ⌘] 前进后退，⌘↑ 上一层",
                    "在硬盘池搜索 = 搜全部已索引硬盘；进了某块盘只搜这块",
                    "每条结果都标出「盘名 › 上级目录」，双击可跳到所在位置"
                ])

                section("导出与 .cyan 搬家", [
                    "工具栏 ↑（或 ⇧⌘E）导出当前页：硬盘池 / 当前文件夹 / 搜索结果",
                    "格式五选一：xlsx / csv / json / md / txt，字节列可直接求和",
                    "换电脑：导出数据文件（.cyan），新机器双击或 ⇧⌘I 导入，按索引时间合并"
                ])

                section("版本更新", [
                    "菜单栏「Cyan Clone → 关于 Cyan Clone」→ 点「检查更新」",
                    "有新版会自动下载并安装，也可以启动时后台静默检查"
                ])

                section("快捷键", [
                    "⌘O 添加硬盘　·　⌘[ / ⌘] 后退 / 前进　·　⌘↑ 上一层",
                    "⇧⌘E 导出当前结果　·　⇧⌘I 导入数据文件"
                ])

                section("只读承诺", [
                    "只读目录名、文件属性、为「包」累加体积；不复制、不修改、不删除任何文件",
                    "不联网上传，索引只存在本机；移出索引只删本机记录"
                ])

                footer
            }
            .padding(.horizontal, 30)
            .padding(.vertical, 26)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Cyan Clone 帮助")
                .font(.system(size: 21, weight: .semibold))
            Text("把移动硬盘的「目录壳」索引到本机，拔了盘也能像 Finder 一样翻。")
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 4) {
            Divider().padding(.vertical, 4)
            Text("还有问题：finalcut@agent.qq.com")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            Text("完整说明见项目里的 USAGE.md")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        }
    }

    private func section(_ title: String, _ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(.primary)
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    HStack(alignment: .top, spacing: 8) {
                        Circle()
                            .fill(Color.accentColor.opacity(0.6))
                            .frame(width: 4, height: 4)
                            .padding(.top, 6)
                        Text(line)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}
