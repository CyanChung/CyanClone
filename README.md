# Cyan Clone 2.0

**硬盘拔掉以后，照样能翻目录、找文件、看空间分布。**
*Browse folders, search across drives and explore disk usage, even when your drives are offline.*

[下载最新版 · Download](https://github.com/CyanChung/CyanClone/releases/latest) · [使用说明](USAGE.md) · [历史版本 · Releases](https://github.com/CyanChung/CyanClone/releases) · [隐私与更新安全](SECURITY.md)

`macOS 14+` · `Apple Silicon` · `Swift / SwiftUI` · `SQLite` · `Sparkle`

![Cyan Clone 2.0 硬盘概览，显示在线状态、可用空间和索引数 / Drive overview](images/hero.png)

Cyan Clone 在本机记录文件名、目录层级、大小和修改时间。扫描只读取原盘的目录和元数据。拔盘后可以查找素材、统计大小、导出清单。要打开素材，仍然需要原盘。以下界面均使用模拟数据。

*Cyan Clone keeps a local index of names, folders, sizes and timestamps. Scanning reads directory metadata without copying file contents. You can search, measure and export listings offline. You still need the drive to open a file. All screenshots use sample data.*

## 安装与升级 / Install and upgrade

从 [GitHub Releases](https://github.com/CyanChung/CyanClone/releases/latest) 下载 DMG，打开后将 `Cyan Clone.app` 拖入「应用程序」。v2.0 的安装包名为 `CyanClone-2.0.dmg`。现有正式版用户也可前往「关于 Cyan Clone → 检查更新」。升级前请等扫描、导入或备份完成并退出旧版。

*Download the DMG from [Releases](https://github.com/CyanChung/CyanClone/releases/latest) and drag the app into Applications. Existing release builds can check for updates from About Cyan Clone. Finish scans, imports and backups before switching versions.*

| 你的情况 | 第一次打开 v2.0 时 |
| --- | --- |
| 第一次使用 · New installation | 选择常用的本机文件夹，点「创建工作库」。Choose where to save your local library. |
| 从 v1.31 升级 · Upgrading from v1.31 | 保留迁移选项，确认来源后点「升级并打开」。旧索引留在原处。Import the old index into a new library. The original stays in place. |
| 已经有工作库 · Existing library | 点「打开已有工作库…」，选原来的 `.cclibrary`。试用版和正式版分别记住位置。Open your existing library, including one created by a trial build. |

![设置本机工作库，迁移旧版主索引 / Migrate an existing index](images/workspace.png)

用「文件 → 备份工作库…」保存含索引和扫描历史的独立副本。工作库不含原始素材。请避免两个版本同时写入同一份工作库。

*File → Back Up Library saves a separate copy of indexes and scan history. It does not back up the source files. Only one app version should write to a library at a time.*

## 硬盘池 / Drive pool

「硬盘概览」提供卡片、列表和气泡三种布局。按在线状态、剩余空间或最近同步时间找盘。橙色表示剩余空间不超过 10%。文件夹索引不计入整盘容量，统计值来自上次扫描。

*Switch between cards, a list and bubbles. Filter by connection or low space and sort by the last sync. Amber marks drives with 10% free space or less. Capacity figures come from the last scan and exclude folder-only indexes.*

### 层级环图 / Folder rings

由内向外最多看三层。点一个扇区，右侧列出它的同级项目。用 ↑ ↓ 换项目，← → 换层级。双击进入文件夹，点圆心或按 ⌘↑ 返回。图中的百分比以当前分析的目录为准。

*Select a segment to see its siblings. Use ↑ ↓ to move between items and ← → to change rings. Double-click a folder to open it. Click the center or press ⌘↑ to return.*

![层级环图中选中纪录片子目录后，右侧显示同级目录 / Sibling ranking in folder rings](images/rings.png)

### 空间地图与扫描变化 / Space map and scan history

空间地图按已索引容量或文件数分配面积。扫描变化可比较同一范围内最近 24 次扫描，每次记录总量和最大的 12 个一级目录。「缺测」表示缺少可比较的数据。

*The map sizes blocks by indexed bytes or file count. History compares up to 24 scans of the same scope, tracking totals and the 12 largest top-level folders per scan. Missing values are marked separately from zero.*

| 空间地图 · Map | 扫描变化 · Changes |
| --- | --- |
| [![按面积比较一级目录 / Space map](images/map.png)](images/map.png) | [![比较两次扫描 / Scan comparison](images/history.png)](images/history.png) |

## 离线浏览 / Browse offline

按 ⌘O 添加硬盘或文件夹。扫描深度默认 5 级，可选 1–8 级，每次扫描上限 180 万项。搜索范围取决于已索引的层级。原盘在线时可以在浏览中补测文件夹大小，`≥` 表示已知下限。

*Press ⌘O to index a drive or folder. Scans default to five levels, support one to eight levels and cover up to 1.8 million items per scan. Searches cover indexed levels. Online measurements marked `≥` are lower bounds.*

分栏中直接上下拖动即可多选，按住 ⌘ 拖动可以加选。右侧简介显示合计大小，底部路径栏可以跳回任意一级。列表与图标视图支持框选。

*Drag vertically to select rows in a column. Hold ⌘ to add to the selection. The inspector shows the combined size. List and icon views also support rectangle selection.*

![分栏连续多选和大小合计 / Multiple selection and combined size](images/feature-browse.png)

## 跨盘搜索与快速切换 / Search and switch drives

在硬盘池搜索全部硬盘，或进入某块盘后限定范围。按 ⌘[、⌘] 翻页。打开一条结果后按 ⌘[，会回到原来的关键词、筛选条件、页码和选中行。

*Search all indexes from the pool or narrow the scope to one drive. Use ⌘[ and ⌘] to change pages. After opening a result, ⌘[ returns to the same filtered page and selection.*

![多个硬盘中同一项目的搜索结果 / Cross-drive search](images/feature-search.png)

⌘K 可按盘名、别名、设备型号或路径快速切换。回车继续上次浏览，⌘↩ 从根目录打开。同名索引会显示额外线索，序列号最多提示末四位。

*Press ⌘K to find drives by name, alias, model or path. Return resumes your last location and ⌘↩ opens the root. Serial hints show at most the final four characters.*

<img src="images/switch.png" width="528" alt="按设备型号快速切盘 / Switch drives by model">

## 导出与迁移 / Export and transfer

| 用途 / Purpose | 操作 / Action |
| --- | --- |
| 交付清单 · Share a list | ⇧⌘E 导出硬盘池、当前目录或搜索结果页。Choose Excel, CSV, JSON, Markdown or plain text. |
| 合并索引 · Merge indexes | 导出 `.cyan`，在另一台 Mac 上双击或按 ⇧⌘I 导入。Import a package on another Mac. |
| 带走扫描历史 · Keep history | 备份整个 `.cclibrary`，在另一台 Mac 上按 ⇧⌘O 打开。Back up the library and open the copy on another Mac. |

v2.0 可导入旧版 `.cyan` 和 `index.json`，重新导出即为 SQLite 格式的 v2 数据包。旧版应用无法读取新格式，建议保留原包。也可以在终端指定新的输出文件。

*Import legacy packages or JSON indexes and re-export to the v2 SQLite format. Keep the original for older apps. The command below converts a package into a new file.*

```sh
"/Applications/Cyan Clone.app/Contents/MacOS/CyanClone" --cyan-migrate old.cyan --out new.cyan
```

## 隐私与更新 / Privacy and updates

扫描和检索在本机完成。工作库、数据包和导出的清单可能包含路径、设备标识或电脑名称，分享前请检查。正式版使用 [Sparkle](https://sparkle-project.org) 从 GitHub 检查更新并验证安装包签名。当前构建采用本地签名，未使用 Apple Developer ID 签名或公证，macOS 可能显示相关提示。

*Indexing and search run locally. Check exports for paths, hardware identifiers and computer names before sharing. Sparkle verifies the update archive downloaded from GitHub. This build uses ad hoc code signing and has no Developer ID signature or notarization.*

## 帮助与联系 / Help and contact

![Cyan Clone v2.0 帮助与邮箱入口 / Help and email contact](images/help.png)

在「帮助 → Cyan Clone 帮助」中按主题浏览，或搜索「迁移」「环图」「多选」等关键词。点击帮助或关于窗口中的邮箱，即可用默认邮件应用写信给作者。

*Open Help → Cyan Clone Help to browse by topic or search the guide. Click the email address in Help or About to compose a message in your default mail app.*

## 从源码构建 / Build from source

在 Apple Silicon Mac 上安装 Xcode 命令行工具。仓库包含 Sparkle 框架和发布工具。试用版使用独立的位置记录并关闭更新。发布步骤见 [RELEASING.md](RELEASING.md)。

*Install the Xcode Command Line Tools on Apple Silicon. Sparkle is bundled. Trial builds store library preferences separately and disable updates.*

```sh
./build.sh
zsh Tests/run.sh "Cyan Clone.app"
./build.sh --trial
```

命令行也可单独扫描一个目录。*To scan one folder from the command line, run*

```sh
"./Cyan Clone.app/Contents/MacOS/CyanClone" --scan /Volumes/MyDisk --depth 5 --out /tmp/mydisk.json
```

[使用说明](USAGE.md) · 联系作者 / Contact [finalcut@agent.qq.com](mailto:finalcut@agent.qq.com) · [MIT](LICENSE) © 2026 CyanChung
