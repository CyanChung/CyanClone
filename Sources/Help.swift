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
        let size = NSSize(width: 650, height: 520)
        let hosting = NSHostingView(rootView: HelpView())
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: [.titled, .closable, .resizable],
                         backing: .buffered,
                         defer: false)
        w.title = "Cyan Clone 帮助"
        w.isReleasedWhenClosed = false
        w.backgroundColor = .windowBackgroundColor
        w.contentView = hosting
        w.contentMinSize = NSSize(width: 540, height: 395)
        return w
    }
}

private enum HelpTopic: String, CaseIterable {
    case start = "快速上手"
    case pool = "硬盘池"
    case browse = "浏览与搜索"
    case library = "工作库与备份"
    case transfer = "导入与导出"
}

private struct HelpEntry: Identifiable {
    let topic: HelpTopic
    let icon: String
    let title: String
    let text: String
    let shortcut: String
    var id: String { title }

    init(_ topic: HelpTopic, _ icon: String, _ title: String, _ text: String, _ shortcut: String = "") {
        self.topic = topic
        self.icon = icon
        self.title = title
        self.text = text
        self.shortcut = shortcut
    }

    @MainActor static let guide = [
        HelpEntry(.start, "books.vertical", "选择本机工作库",
                  "首次打开时，选一个常用位置保存 .cclibrary。已有工作库就点「打开已有工作库…」。"),
        HelpEntry(.start, "externaldrive.badge.plus", "添加硬盘或文件夹",
                  "选择扫描范围，点「开始扫描」。默认索引 5 级，可选 1–8 级。扫描只读取目录和文件属性。", "⌘O"),
        HelpEntry(.start, "folder", "拔盘后继续浏览",
                  "从侧栏选一块盘，切换分栏、列表或图标视图。离线时能查目录和大小，查看原文件需要接回硬盘。"),
        HelpEntry(.start, "arrow.left.arrow.right", "快速切换硬盘",
                  "输入盘名、别名、路径或设备型号。回车继续上次浏览，按 ⌘↩ 从根目录打开。", "⌘K"),
        HelpEntry(.start, "arrow.triangle.2.circlepath", "同步索引",
                  "接回原盘后点「同步」更新目录。「全部同步」会更新所有已确认来源的在线索引，包括筛选范围外的盘。"),

        HelpEntry(.pool, "square.grid.2x2", "硬盘概览",
                  "切换卡片、列表或气泡，按连接状态筛选。可用空间取自上次扫描，剩余不超过 10% 时显示橙色。"),
        HelpEntry(.pool, "rectangle.split.3x3", "空间地图",
                  "色块面积代表已索引容量或文件数。单击查看占比，双击文件夹进入下一层。"),
        HelpEntry(.pool, "chart.pie", "层级环图",
                  "从内到外最多显示三层。用 ↑ ↓ 选择同级项目，← → 切换内外圈。右侧百分比以当前分析的目录为准。"),
        HelpEntry(.pool, "arrow.up.circle", "返回上一级",
                  "在地图或环图中进入文件夹后，可点路径返回。环图也可以点圆心。点「浏览目录」切回常规视图。", "⌘↑"),
        HelpEntry(.pool, "chart.line.uptrend.xyaxis", "扫描变化",
                  "同一范围和深度最多保留 \(ScanHistoryEntry.limit) 次记录。有两次记录即可对比，「缺测」表示缺少可比较的记录。"),

        HelpEntry(.browse, "rectangle.split.3x1", "分栏浏览",
                  "单击文件夹向右展开，按回车进入。用 ← → 在父子列间移动，按 ⌘↑ 返回上一级。"),
        HelpEntry(.browse, "checklist", "拖动多选",
                  "在分栏内上下拖动，按住 ⌘ 拖动可加选。列表和图标视图可从空白处框选。简介栏显示合计大小。"),
        HelpEntry(.browse, "magnifyingglass", "跨盘搜索",
                  "在硬盘池搜索所有已索引硬盘。进入某块盘后默认只查该盘，可切换到「全部硬盘」并按文件类型筛选。"),
        HelpEntry(.browse, "doc.text.magnifyingglass", "翻页和返回搜索结果",
                  "每页最多 \(LibraryStore.searchResultLimit) 项。用 ⌘[ 和 ⌘] 翻页。打开结果后按 ⌘[，回到原来的页码和选中行。", "⌘[   ⌘]"),
        HelpEntry(.browse, "folder.badge.questionmark", "找不到某个文件",
                  "检查搜索范围和索引深度。若目录未收录，接回原盘，右键点侧栏中的盘名，选择「更改索引深度…」。"),

        HelpEntry(.library, "arrow.up.doc", "从旧版迁移",
                  "首次建库时勾选「迁移旧版硬盘索引和扫描历史」，核对来源后点「升级并打开」。原索引保留在原处。"),
        HelpEntry(.library, "folder.badge.gearshape", "打开已有工作库",
                  "用「文件 → 打开工作库…」选择 .cclibrary。试用版和正式版各自记住位置，切换版本前请先退出旧版。", "⇧⌘O"),
        HelpEntry(.library, "externaldrive.badge.timemachine", "备份工作库",
                  "「文件 → 备份工作库…」保存索引和扫描历史，不含原始文件。按 ⇧⌘O 打开备份副本。"),
        HelpEntry(.library, "externaldrive", "移动或重新连接",
                  "用「文件 → 在 Finder 中显示工作库」定位。退出应用后移动整个库。外置盘断开时，接回后点「重试」。"),
        HelpEntry(.library, "clock.arrow.circlepath", "恢复上次索引备份",
                  "主索引损坏时，核对内置备份后选「文件 → 恢复上次索引备份…」。损坏的原文件会单独保留。"),

        HelpEntry(.transfer, "tablecells", "导出当前结果",
                  "可将硬盘概览或目录导出为 Excel、CSV、JSON、Markdown 或纯文本。搜索时只导出当前页。", "⇧⌘E"),
        HelpEntry(.transfer, "shippingbox", "将索引带到另一台 Mac",
                  "「文件 → 导出数据文件（.cyan）…」打包当前索引。若要保留扫描历史，请备份整个工作库。"),
        HelpEntry(.transfer, "square.and.arrow.down", "导入和合并",
                  "双击 .cyan 或从「文件」菜单导入。同一来源优先保留较新的索引，本机设置的显示名称会保留。", "⇧⌘I"),
        HelpEntry(.transfer, "arrow.triangle.2.circlepath", "转换旧数据包",
                  "导入旧版 .cyan 后，重新导出为新版 .cyan。旧版应用无法打开新格式，请保留原包。"),
        HelpEntry(.transfer, "lock.shield", "分享前检查隐私",
                  "清单可能含文件名和完整路径，数据包还可能含电脑名及设备序列号。请只与可信的人分享。")
    ]

    @MainActor static func entries(for topic: HelpTopic, query: String) -> [HelpEntry] {
        let terms = query.split(whereSeparator: \.isWhitespace)
        if terms.isEmpty { return guide.filter { $0.topic == topic } }
        var direct: [HelpEntry] = []
        var related: [HelpEntry] = []
        for entry in guide {
            let heading = entry.title + " " + entry.shortcut
            if terms.allSatisfy({ heading.localizedStandardContains(String($0)) }) {
                direct.append(entry)
            } else if query == entry.topic.rawValue || terms.allSatisfy({ term in
                heading.localizedStandardContains(String(term)) || entry.text.localizedStandardContains(String(term))
            }) {
                related.append(entry)
            }
        }
        return direct + related
    }
}

private struct HelpView: View {
    @State private var topic = HelpTopic.start
    @State private var search = ""
    @FocusState private var searching: Bool

    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let entries = HelpEntry.entries(for: topic, query: query)
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable().frame(width: 40, height: 40).accessibilityHidden(true)
                Text("Cyan Clone").font(.system(size: 18, weight: .semibold))
                if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                    Text("v\(version)").font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                searchField
            }
            .padding(.horizontal, 22).padding(.vertical, 14)

            Group {
                if query.isEmpty {
                    Picker("帮助主题", selection: $topic) {
                        ForEach(HelpTopic.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden()
                } else {
                    HStack {
                        Text("全部主题 · \(entries.count) 条结果").foregroundStyle(.secondary)
                        Spacer()
                        Button("返回\(topic.rawValue)") { clearSearch() }.buttonStyle(.link)
                    }
                }
            }
            .frame(height: 26).padding(.horizontal, 24).padding(.bottom, 12)

            Divider()
            if entries.isEmpty {
                ContentUnavailableView("没有相关帮助", systemImage: "magnifyingglass",
                                       description: Text("试试「迁移」「环图」或「多选」"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(entries) { entry in
                            if entry.id != entries.first?.id { Divider().padding(.leading, 43) }
                            row(entry)
                        }
                    }
                    .padding(.horizontal, 24).padding(.vertical, 4)
                }
                .id(query.isEmpty ? topic.rawValue : "search-" + query)
            }
            Divider()
            HStack(spacing: 8) {
                MailRow()
                Spacer()
                if !IndexStorage.isTrial {
                    Button("检查更新") { UpdaterController.shared.checkForUpdates() }
                        .controlSize(.small)
                }
            }
            .padding(.leading, 14).padding(.trailing, 24).padding(.vertical, 10)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .tint(BrandVariant.accent)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("搜索帮助", text: $search)
                .textFieldStyle(.plain)
                .focused($searching)
                .onExitCommand(perform: clearSearch)
            if !search.isEmpty {
                Button(action: clearSearch) {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain).accessibilityLabel("清除搜索")
            }
        }
        .padding(.horizontal, 9).frame(width: 188, height: 28)
        .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(searching ? BrandVariant.accent : .clear))
    }

    private func clearSearch() {
        search = ""
        searching = false
    }

    private func row(_ entry: HelpEntry) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: entry.icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(PoolInk.focus)
                .frame(width: 31, height: 31)
                .background(PoolInk.accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 8))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(entry.title).font(.system(size: 13, weight: .semibold))
                    if !query.isEmpty {
                        Text(entry.topic.rawValue).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    if !entry.shortcut.isEmpty {
                        Text(entry.shortcut).font(.system(size: 11, weight: .medium))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 4))
                    }
                }
                Text(entry.text).font(.system(size: 12)).foregroundStyle(.secondary)
                    .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .padding(.vertical, 13)
    }
}
