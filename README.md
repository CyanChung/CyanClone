# Cyan Clone

> **拔了盘，也能继续翻你的移动硬盘 —— Cyan Clone 只保存「目录壳」，从不复制文件内容。**
>
> *Keep browsing your external drives after you unplug them — Cyan Clone saves only the directory shell, never file contents.*

**Cyan Clone** 是一个只读的 macOS 小工具：把移动硬盘的**目录壳**——文件夹层级、文件和文件夹的名字、大小、修改时间——索引到本机，不复制一个字节的文件内容。索引过的盘，插不插在电脑上都能像 Finder 一样翻（分栏 / 列表 / 图标），也能跨盘搜索。首页是「硬盘池」，每块盘一张卡片。Swift / SwiftUI 写成，内置 [Sparkle](https://sparkle-project.org) 自动更新，数据全部留在本机。需要 macOS 14+ / Apple Silicon。

*Cyan Clone is a tiny read-only macOS utility that indexes the **directory shell** of your external drives — the folder hierarchy, names, sizes and modification dates — without copying a single byte of file content. Once a drive is indexed you can browse it like Finder (column, list or icon view) and search across every indexed drive, plugged in or not. The home screen is a “drive pool” with one card per disk. Written in Swift / SwiftUI, with built-in Sparkle auto-update, and all data stays on your Mac. Requires macOS 14+ / Apple Silicon.*

`macOS 14+` · `Apple Silicon` · `Swift / SwiftUI` · `内置自动更新 Auto-update` · `本地索引 Local-only` · `v1.31 (2026.12.01)` · `全程只读 Read-only`

![Cyan Clone 硬盘池首页 / Drive pool](images/hero.png)

**一句话定位：把移动硬盘的「目录壳」索引到本机，拔了盘也能像 Finder 一样翻目录、跨盘搜索，全程不复制文件内容。**

*In one line: index the directory shell of your drives locally, then browse and search them like Finder — plugged in or not — without copying any file content.*

## 它解决什么 / Why it exists

素材盘、项目盘堆在工作室，人一出门就断片：想确认「去年那个项目的素材在哪块盘、多大、哪天改的」，只能把盘一块块插上翻。剪辑师、摄影和后期手里往往好几块移动硬盘，文件名记不住、层级理不清，交接时也说不清盘里到底有什么。

*Studio shelves fill up with project drives, and the moment you leave the desk the details are gone: which disk holds last year’s footage, how big it is, when it was last touched. Plugging each drive in just to look is painful, and hand-offs turn into guesswork.*

整盘拷到本机太占空间，传云端又不放心。Cyan Clone 只留一份「壳」——层级、文件夹名、文件名、大小、修改时间——一份索引几 MB，拔盘后照样能翻、能搜、能交清单。

*Copying whole drives is wasteful; uploading them is worse. Cyan Clone keeps only the shell — hierarchy, names, sizes, dates — a few megabytes of index that stays browsable, searchable and exportable after the drive is gone.*

> 它是**索引，不是备份**：双击文件不会打开它，原盘插着时才会在 Finder 里定位到它。
>
> *It is an **index, not a backup**: double-clicking a file won’t open it; it will only be revealed in Finder while the original drive is mounted.*

## 只存「目录壳」，不复制一个字节的文件内容 / Directory shell only

![硬盘池：每块盘一张卡片 / One card per drive](images/feature-pool.png)

扫描时只记层级、文件夹名、文件名、大小和修改时间，不打开、不复制文件内容。首页是**硬盘池**：每块盘一张卡片，容量条、已用百分比、已索引大小、顶层文件夹气泡一览，点气泡直接落到那个文件夹。

*Scanning records hierarchy, names, sizes and modification dates only — it never opens or copies file content. The home screen is a **drive pool**: one card per disk with capacity bar, used percentage, indexed size and bubbles for the top-level folders; click a bubble to jump straight into that folder.*

卡片会标出是**整盘**还是**文件夹**范围（文件夹索引不显示整盘容量，避免误读），整盘索引的卡片排前面；顶部一行「最后同步」显示全部硬盘里最近一次同步的时间，右边是「全部同步」，每张卡片右上角也有自己的同步按钮。

*Each card states whether it indexes a **whole disk** or **a folder** (folder indexes hide disk capacity to avoid confusion), with whole disks listed first. The top row shows the most recent sync across all drives, a “Sync all” button, and every card has its own refresh button.*

## 拔了盘，也能像 Finder 一样翻 / Browse like Finder

![分栏 / 列表 / 图标视图 / Column, list and icon views](images/feature-browse.png)

双击进文件夹、‹ › 返回前进（`⌘[` / `⌘]`）、`⌘↑` 上一层、底部面包屑跳到任意一级；点列标题按名称 / 修改日期 / 大小 / 种类排序，再点切换升降序。默认**分栏**视图，也能切列表和图标，选择会被记住。

*Double-click to enter, `⌘[` / `⌘]` to go back and forward, `⌘↑` for the parent, and the breadcrumb jumps to any level. Click a column header to sort by name, date, size or kind, click again to reverse. The default is **column** view; list and icon views are one click away and the choice is remembered.*

分栏视图和 Finder 一致：单击文件夹只是往右展开下一列，窗口当前位置不变；想真正走进去就点面包屑，或切回列表视图双击。列宽会按该列最长的名字自动算（上限 560pt），超长素材名也不再被截成省略号，想更宽可以直接拖列边界。

*Column view behaves like Finder: a single click only expands the next column without moving your current location — use the breadcrumb or switch to list view to actually go in. Column widths auto-fit the longest name in that column (capped at 560pt), so long footage names are no longer truncated, and you can drag the dividers wider.*

### 多选与合计大小 / Multi-select and combined size

多选规则和 Finder 一致：`⌘` 点击加选 / 再点取消，`⇧` 点击连选一段；在**列表和图标**视图里还能按住鼠标拖出选框（橡皮筋），按住 `⌘` 拖是加选。多选之后右侧简介栏会显示**合计大小**（种类构成、平均每项、共同所在目录），底部状态栏同时报「已选 N 项 · 合计 X」。

*Selection works like Finder: `⌘`-click to toggle an item, `⇧`-click to select a range, and in **list or icon** view you can drag a rubber-band marquee (hold `⌘` to add to the existing selection). With several items selected, the inspector shows the **combined size** — kind breakdown, average per item, shared parent folder — and the status bar reports “N selected · total X”.*

## 跨盘搜索，忘了在哪块盘也能找 / Search every drive at once

![跨盘搜索结果 / Cross-drive search results](images/feature-search.png)

在**硬盘池**（没进任何盘）搜索，查的是所有已索引硬盘，结果里带「盘名 › 上级目录」；**进了某块盘**再搜，只查这块盘。结果页顶部有「当前硬盘 / 全部硬盘」切换，临时想跨盘找一下不用退回硬盘池。

*Searching from the **drive pool** covers every indexed drive, and each hit shows “drive › parent folder”. Searching **inside a drive** covers just that drive. A toggle at the top of the results lets you switch between the current drive and all drives without going back to the pool.*

搜索只覆盖已索引到的层级——深度设到几级，就搜到几级。

*Search only covers what has been indexed: set the depth to five levels and you can search five levels deep.*

## 深度、同步与硬盘型号 / Depth, sync and hardware info

- **索引深度**默认 **5 级**，可选 **1–8 级**：全局默认在工具栏 ＋ →「默认扫描深度」；单块盘在侧栏右键或卡片菜单 →「**更改索引深度…**」，选层级再确认。深度越大记录越全，但大盘扫得更久、索引更大；6 级以上面板里会先给出提示。最后一级的文件夹名字后带 `…`，点进去会提示「索引到这一层为止」。
- **同步**：卡片右上角 ⟳ 沿用上次的范围和深度直接重扫；菜单里可更改深度、改扫描范围、移除索引、在 Finder 中显示。顶部「全部同步」把所有已挂载的盘按各自范围排队重扫。
- **硬件信息**：扫描 / 同步时通过 IOKit 读出型号、总线（USB / PCIe / 内置）、介质（固态 / 机械）、文件系统、容量，例如 `Samsung PSSD T7 · USB · exFAT`，拔盘后依然保留。
- **自定义名称**：卡片铅笔按钮或右键 →「重命名显示名称…」，只改 App 里显示的名字，**不会重命名硬盘本身**，留空即恢复原名。

- *Index depth — defaults to **5 levels**, adjustable from **1 to 8**: set the global default from the toolbar ＋ → “Default scan depth”, or per drive via the sidebar context menu / card menu → “**Change index depth…**”. Deeper means more detail but slower scans and larger indexes; the panel warns you above 6 levels. Folders at the last level end with `…` and open to an “index stops here” notice.*
- *Sync — the ⟳ on a card rescans with the same scope and depth; its menu can change depth or scope, remove the index, or reveal the drive in Finder. “Sync all” queues every mounted drive.*
- *Hardware info — model, bus (USB / PCIe / internal), medium (SSD / HDD), filesystem and capacity are read through IOKit during a scan — e.g. `Samsung PSSD T7 · USB · exFAT` — and kept after the drive is unplugged.*
- *Custom names — the pencil button or right-click → “Rename display name…” only changes the label inside the app; the **drive itself is never renamed**, and clearing the field restores the original.*

单次扫描最多收录 **180 万**条目，`.Spotlight-V100`、`.Trashes` 等系统噪声目录自动跳过；扫描全程在后台队列跑，界面不卡。

*A single scan indexes up to **1.8 million** entries and skips system noise such as `.Spotlight-V100` and `.Trashes`; all scanning runs on a background queue so the UI stays responsive.*

### 文件夹大小是实测的 / Folder sizes are measured, not guessed

索引按深度截断，被截断的文件夹只能累加「已展开」的部分。所以真正查看某个文件夹时，App 会在后台**递归实测一次真实字节数**（只读元数据，不打开文件内容），显示精确值而不是模糊的 `≥`；测完整了还会写回索引，排序、导出和硬盘池统计随之变准。

*Because the index is depth-limited, a truncated folder could only add up what had been expanded. So whenever you actually look at a folder, the app **measures its true size recursively in the background** (metadata only, never opening file content) and shows an exact number instead of a fuzzy `≥`. Completed measurements are written back, so sorting, exports and pool statistics get more accurate too.*

## 导出当前结果，用 `.cyan` 整包搬家 / Export, and move house with `.cyan`

![导出面板与五种格式 / Export panel with five formats](images/feature-export.png)

工具栏 ↑（或 文件 →「导出当前结果…」，`⇧⌘E`）导出的是**你当前所在页**：硬盘池导出每块盘一行汇总，某个文件夹导出这一层（勾「包含所有子文件夹」可摊平整棵树），搜索结果导出命中的每一条并附所在位置。

*Toolbar ↑ (or File → “Export Current Results…”, `⇧⌘E`) exports **whatever you are looking at**: the pool exports one row per drive, a folder exports that level (tick “include all subfolders” to flatten the tree), and search results export every hit with its location.*

列一律是 名称 / 种类 / 大小（字节）/ 大小 / 修改日期 / 项数 / 路径；**大小有两列是故意的**——字节列是纯数字，Excel 里可直接 `SUM`，可读那列给人看。

*Columns are always Name / Kind / Size (bytes) / Size / Modified / Items / Path. **Two size columns on purpose**: the byte column is pure numbers you can `SUM` in Excel, the other is for humans.*

| 格式 Format | 适合 Best for |
| --- | --- |
| **Excel（.xlsx）** | 交给客户、做统计透视 / Clients, pivots — frozen header, autofilter, fitted columns |
| **CSV（.csv）** | 通用互换；带 UTF-8 BOM，Excel / Numbers / 飞书 / Google 表格不乱码 / Universal interchange, UTF-8 BOM so nothing turns to mojibake |
| **JSON（.json）** | 再加工、喂脚本；带导出时间、来源、行数等元信息 / Scripts and pipelines, with export time, source and row-count metadata |
| **Markdown（.md）** | 写文档、贴 Notion / GitHub，本身就是表格 / Docs and issue threads — it is already a table |
| **纯文本（.txt）** | 粘聊天窗口、邮件；制表符分隔 / Chat windows and email, tab-separated |

xlsx 是按 OOXML 自己拼的（再用系统 `zip` 打包），没有引第三方库。换电脑用 `.cyan` 数据包：导出后得到一个以日期命名的文件（如 `Cyan-Clone-2026-12-01.cyan`），在新机器上**双击**即可导入（`⇧⌘I`），里面是全部硬盘的目录树、大小、修改时间、硬件型号 / 序列号、自定义名称和索引深度；合并时同一块盘比索引时间，新的覆盖旧的，本地更新则保留本地，本地改过的自定义名称不会被覆盖。

*xlsx files are assembled directly from OOXML and zipped with the system `zip` — no third-party library. To move to another Mac, export a `.cyan` package (named by date, e.g. `Cyan-Clone-2026-12-01.cyan`) and **double-click** it there (or `⇧⌘I`). It carries the full tree, sizes, dates, hardware model / serial, custom names and index depth; on merge, the newer index of the same drive wins, newer local data is kept, and locally renamed drives are never overwritten.*

## 内置帮助 / Built-in help

菜单栏 **帮助 → Cyan Clone 帮助** 会打开一个图示化的小窗口：三步上手（选盘 → 扫描 → 浏览）、六张功能卡片、以及只读承诺。不用翻文档也能想起来怎么用。

*The menu **Help → Cyan Clone Help** opens a small illustrated window: a three-step quick start (pick a drive → scan → browse), six feature cards, and the read-only promise — enough to remember how it works without opening the docs.*

## 一点小彩蛋 / A small easter egg

![侧栏左下角的小 C 与小篆 / The tiny C and the seal script](images/feature-egg.png)

侧栏左下角有个很小的 C。点一下，它会在**月亮 / 星芒 / 太阳**三个标记里随机换一个（只换这个 C，界面强调色固定青绿、App 图标也不跟着变），选择下次打开还记得。同时右边会浮出小篆「**星漢燦爛**」（繁体、右起，3 秒淡出）；第 1、3、5、7、9… 次这种**奇数次**点击，字四周还会炸一小圈金色礼花，偶数次只出字。

*There is a tiny C at the bottom-left of the sidebar. Click it and it cycles randomly between **moon / star / sun** (only that glyph changes — the accent colour stays teal and the app icon is untouched), and the choice persists. Meanwhile the seal-script phrase “**星漢燦爛**” fades in on the right (traditional characters, right-to-left, gone in three seconds). On the 1st, 3rd, 5th, 7th… **odd-numbered** clicks a small burst of gold confetti goes off; even clicks just show the characters.*

## 版本更新 / Updates

菜单栏 **Cyan Clone → 关于 Cyan Clone** 里有一个「检查更新」按钮，走 [Sparkle](https://sparkle-project.org) 从 GitHub Releases 自动检查新版本，有新版就**自动下载并安装**；App 启动时也会在后台静默检查一次。

*Under **Cyan Clone → About Cyan Clone** there is a “Check for Updates” button. It uses [Sparkle](https://sparkle-project.org) against GitHub Releases and **downloads and installs** a new version automatically; the app also checks quietly in the background at launch.*

> 每次更新都有 **EdDSA 数字签名**，只有仓库所有者能发布新版本，别人推不了假更新。万一检查失败，细节会写进 `~/Library/Logs/Cyan Clone Updates.log`。详见 [SECURITY.md](SECURITY.md)。
>
> *Every update is **EdDSA-signed**, so only the repository owner can ship one — a forged update would be rejected. If a check fails, the details land in `~/Library/Logs/Cyan Clone Updates.log`. See [SECURITY.md](SECURITY.md).*

## 下载与安装 / Download and install

从 [Releases](../../releases) 下载最新的 DMG（如 `CyanClone-1.31.dmg`），打开后把 `Cyan Clone.app` 拖进「应用程序」。

*Grab the latest DMG from [Releases](../../releases) (e.g. `CyanClone-1.31.dmg`), open it, and drag `Cyan Clone.app` into Applications.*

1. 把 `Cyan Clone.app` 拖进「应用程序」。 *Drag `Cyan Clone.app` into Applications.*
2. 第一次打开若提示「无法验证开发者」：右键点 App → **打开**（绕过 Gatekeeper）。 *If macOS says the developer cannot be verified, right-click the app → **Open**.*
3. 系统首次会问一次「是否允许访问可移除卷上的文件」，选**允许**。 *The first launch asks for access to removable volumes — choose **Allow**.*

> 仅支持 **macOS 14+ / Apple Silicon**。已内置 Sparkle 自动更新，装好后在「关于 → 检查更新」即可收到后续版本。
>
> ***macOS 14+ / Apple Silicon** only. Sparkle auto-update is built in — after installing, “About → Check for Updates” receives future versions.*

## 快速上手（3 步）/ Quick start

1. 点工具栏 **＋**（或 `⌘O`）→ 选中移动硬盘（默认定位到 `/Volumes`）→ **开始扫描**。 *Click **＋** in the toolbar (or `⌘O`), pick the drive, then **Start Scan**.*
2. 扫完就出现在左侧栏和硬盘池里，可以继续加第二块、第三块盘。 *It appears in the sidebar and the pool; add as many drives as you like.*
3. 以后随时点进来看，**不用插盘**；想更新就点卡片右上角 ⟳ 同步，或顶部「全部同步」。 *Browse it any time — **no need to plug the drive in**. To refresh, hit ⟳ on the card or “Sync all”.*

更完整的操作说明（深度、范围、搜索、多选、快捷键、常见问题）见 **[USAGE.md](USAGE.md)**。

*A fuller manual — depth, scope, search, multi-select, shortcuts, FAQ — lives in **[USAGE.md](USAGE.md)**.*

## 速查表 / Cheat sheet

| 想做什么 What | 入口 Where | 结果 Result |
| --- | --- | --- |
| 导出当前页的清单 Export the current view | 工具栏 ↑ / 文件 →「导出当前结果…」`⇧⌘E` | xlsx / csv / json / md / txt 五选一 |
| 把全部索引打包带走 Pack the whole index | 工具栏 ↑ →「导出数据文件（.cyan）…」 | 一个以日期命名的 `.cyan` 文件 / a dated `.cyan` file |
| 在新电脑导入 Import elsewhere | 双击 `.cyan` / 文件 →「导入数据文件…」`⇧⌘I` | 按索引时间合并 / merged by index time |

## 隐私与只读承诺 / Privacy and the read-only promise

**它只做读操作**：列目录名、读文件 / 文件夹属性（大小、修改时间、类型）、为 `.app` / `.fcpbundle` 这类「包」累加内部大小、通过 IOKit 查询硬件信息。

***It only reads**: directory listings, file and folder attributes (size, modification date, kind), the recursive size of packages like `.app` / `.fcpbundle`, and hardware details via IOKit.*

![只读承诺：三条只读操作与关于窗口 / The read-only promise and About window](images/feature-privacy.png)

**它从不做**：不打开文件内容（因此不会改 atime、隔离属性或 Spotlight 索引）、不写 / 删 / 移 / 复制 / 改名任何文件、不申请管理员权限、不用 `sudo`、不执行外部命令、不跟随符号链接。**唯一的联网行为是「检查更新」时下载新版本**（只读不写、不上传任何本地数据）。

***It never**: opens file contents (so it won’t touch atime, quarantine flags or Spotlight), writes / deletes / moves / copies / renames any file, asks for admin rights, uses `sudo`, runs external commands, or follows symlinks. **The only network activity is downloading a new version when checking for updates** — nothing is uploaded.*

**写操作只有一处**：把索引存到本机 `~/Library/Application Support/Cyan Clone/index.json`（外加 App 自己的偏好设置）。「移除索引」只从这份 JSON 里删掉一条记录，硬盘上的文件一个都不动。**本地索引，数据不出本机。**

*The only write is the local index at `~/Library/Application Support/Cyan Clone/index.json` (plus the app’s own preferences). “Remove index” deletes one record from that JSON and touches nothing on the drive. **Local index, data never leaves your Mac.***

想自己验证：活动监视器里看写入应只有那个目录；`ls -lh ~/Library/Application\ Support/Cyan\ Clone/` 只有一个 `index.json`；退出 App 删掉这个文件夹就能彻底清掉痕迹。

*To verify it yourself: Activity Monitor should show writes only to that folder; `ls -lh ~/Library/Application\ Support/Cyan\ Clone/` shows a single `index.json`; quit the app and delete that folder to erase every trace.*

## 从源码构建 / Build from source

需要 **Xcode 命令行工具**（Sparkle 框架已随仓库带上，无需额外下载）：

*Requires the **Xcode command line tools** (the Sparkle framework ships with the repo, nothing else to download):*

```sh
./build.sh          # 产出 Cyan Clone.app + Cyan-Clone.dmg
```

`build.sh` 会链接 `Vendor/Sparkle.framework` 并嵌入 App；手动编译时加上框架搜索路径：

*`build.sh` links `Vendor/Sparkle.framework` into the app; to compile by hand, add the framework search path:*

```sh
swiftc -O -swift-version 5 -target arm64-apple-macos14.0 \
  -F Vendor -framework Sparkle \
  -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
  -o CyanClone Sources/*.swift
```

> 自行分发时改 `build.sh` 里的 `SUFeedURL` 指向你自己的 appcast 即可。
>
> *To ship your own build, point `SUFeedURL` in `build.sh` at your own appcast.*

版本号写在 `build.sh` 生成的 `Info.plist` 里（`CFBundleShortVersionString`）。也可以命令行单独扫一块盘、批量建索引：

*The version lives in the generated `Info.plist` (`CFBundleShortVersionString`). You can also scan a single drive from the command line:*

```sh
"./Cyan Clone.app/Contents/MacOS/CyanClone" --scan /Volumes/MyDisk --depth 5 --out /tmp/mydisk.json
```

## 目录结构 / Project layout

顶层是 `build.sh`、`publish_update.sh`（发版生成签名 appcast）、`AppIcon.icns`、`Resources/`（品牌 SVG、小篆线稿）、`Sources/`、`Vendor/`（Sparkle 框架与签名工具）与 `README.md`。

*Top level: `build.sh`, `publish_update.sh` (builds the signed appcast), `AppIcon.icns`, `Resources/` (brand SVGs, seal-script line art), `Sources/`, `Vendor/` (Sparkle framework and signing tools), and `README.md`.*

```
Sources/
  Scanner.swift     深度受限的扫描器 + 按需实测目录大小（只读元数据；180 万条目上限）
  Models.swift      节点 / 硬盘 / 排序模型
  Library.swift     索引库、多选、导航、搜索、持久化
  ContentView.swift 窗口、工具栏、路径栏、搜索、状态栏
  PoolView.swift    硬盘池：卡片、容量条、气泡装箱
  ListView.swift    列表视图（多选 + 框选）
  ColumnView.swift  分栏视图 + 图标视图（多选 + 框选）
  Marquee.swift     橡皮筋框选：位置收集、选框、⌘ 加选
  Sidebar.swift     侧栏 + 左下角的小 C（点击随机换标记）
  Brand.swift       品牌图形（C + 月亮/星芒/太阳，深浅两套画法）
  SealGlyph.swift   小篆字形（星/漢/燦/爛，骨架重绘）+ 右起排版
  Help.swift        内置帮助窗口（图示版）
  Updater.swift     Sparkle 自动更新控制器 + 更新日志
  Inspector.swift   简介面板（单项 / 多选合计）
  Icons.swift       图标缓存与格式化
  KindName.swift    文件种类中文名
```

## 许可 / License

[MIT](LICENSE) © 2026 CyanChung

## 联系作者 / Contact

有问题、想加功能、或者用着不对劲：`finalcut@agent.qq.com`（App 里「关于」窗口最下面那行邮箱点一下，就能直接写信过来）。

*Bugs, feature requests, or something feels off: `finalcut@agent.qq.com` — or click the email row at the bottom of the About window and it opens a draft for you.*
