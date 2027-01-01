import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension LibraryStore {
    func chooseBackupDestination() {
        guard let current = backupSource else { return }
        let panel = NSOpenPanel()
        panel.title = "备份工作库"
        panel.message = "选择存放副本的文件夹。备份包括当前硬盘索引和扫描历史，完成后继续使用原工作库。"
        panel.prompt = "备份到这里"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false
        guard panel.runModal() == .OK, let parent = panel.url,
              let library = backupSource, library.directory == current.directory else { return }
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier:"en_US_POSIX")
        stamp.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let base = library.directory.deletingPathExtension().lastPathComponent
        let destination = parent.appendingPathComponent("\(base) 备份 \(stamp.string(from:Date())).cclibrary", isDirectory:true)
        backupStatus = "正在备份工作库，准备校验 \(library.volumes.count) 份索引…"
        let update: @Sendable (Int,Int) -> Void = { [weak self] done, total in
            Task { @MainActor in
                guard let self, self.backupTask?.isCancelled == false else { return }
                self.backupStatus = "正在备份工作库，已校验 \(done) / \(total) 份索引"
            }
        }
        backupTask = Task {
            defer {
                backupTask = nil
                backupStatus = nil
            }
            let worker = Task.detached(priority:.utility) {
                try IndexStorage.backup(library, to:destination, progress:update)
            }
            do {
                try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: { worker.cancel() }
                setWorkspaceIcon(at:destination)
                let alert = NSAlert()
                alert.messageText = "工作库备份完成"
                alert.informativeText = "\(destination.lastPathComponent)\n\(library.volumes.count) 份索引 · \(library.scanHistory.count) 条扫描历史\n仍在使用「\(library.directory.lastPathComponent)」。"
                alert.addButton(withTitle:"在 Finder 中显示")
                alert.addButton(withTitle:"好")
                if alert.runModal() == .alertFirstButtonReturn {
                    NSWorkspace.shared.activateFileViewerSelecting([destination])
                }
            } catch is CancellationError {
                // 暂存目录由存储层撤销，不切换工作库。
            } catch {
                errorMessage = "备份未完成。\(error.localizedDescription)"
            }
        }
    }

    func cancelBackup() {
        backupTask?.cancel()
        backupStatus = "正在取消备份…"
    }

    func chooseExistingWorkspace() {
        guard canChangeWorkspace else { return }
        let panel = NSOpenPanel()
        panel.title = "打开 Cyan Clone 工作库"
        panel.prompt = "打开"
        panel.allowedContentTypes = [UTType(exportedAs:"com.cyan.cyanclone.workspace", conformingTo:.package)]
        panel.treatsFilePackagesAsDirectories = false
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if let url = workspaceURL { panel.directoryURL = url.deletingLastPathComponent() }
        else if FileManager.default.fileExists(atPath:IndexStorage.defaultURL.path) {
            panel.directoryURL = IndexStorage.support
        }
        if panel.runModal() == .OK, let url = panel.url { openWorkspace(url) }
    }
}

struct WorkspaceSetupView: View {
    @EnvironmentObject private var library: LibraryStore
    @State private var folder = IndexStorage.support
    @State private var name = IndexStorage.defaultURL.deletingPathExtension().lastPathComponent
    @State private var migrate = true
    @State private var startedNew = false
    @State private var sources = IndexStorage.availableLegacy
    @State private var selectedSource = 0
    @State private var hasSelection = IndexStorage.hasSelection

    private var location: URL? {
        var base = name.trimmingCharacters(in:.whitespacesAndNewlines)
        if base.lowercased().hasSuffix(".cclibrary") { base.removeLast(".cclibrary".count) }
        guard !base.isEmpty, !base.hasPrefix("."),
              base.rangeOfCharacter(from:CharacterSet(charactersIn:"/:").union(.controlCharacters)) == nil else { return nil }
        return folder.appendingPathComponent(base + ".cclibrary", isDirectory:true)
    }

    private var reconnect: Bool {
        library.workspaceURL == nil && hasSelection && !startedNew
    }

    private var shouldMigrate: Bool {
        !sources.isEmpty && migrate && library.workspaceURL == nil
    }

    var body: some View {
        VStack(spacing: 20) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().frame(width: 96, height: 96)
                .accessibilityHidden(true)
            if library.openingIndex {
                Text(library.migratingWorkspace ? "正在升级旧索引" : "正在打开工作库")
                    .font(.title2.bold())
                ProgressView().controlSize(.small)
                if library.migratingWorkspace {
                    Text("正在建立目录和搜索索引。旧数据会保留在原处，完成后自动打开新库。")
                        .foregroundStyle(.secondary)
                }
            } else if reconnect {
                Text("暂时无法打开工作库").font(.largeTitle.bold())
                issue
                HStack(spacing: 12) {
                    Button("新建工作库…") {
                        startedNew = true
                        migrate = false
                        library.showWorkspacePicker(true)
                    }
                    Button("打开已有工作库…") { library.chooseExistingWorkspace() }
                    Button("重试") { library.openWorkspace() }.keyboardShortcut(.defaultAction)
                }.controlSize(.large)
            } else {
                VStack(spacing: 8) {
                    Text(library.workspaceURL == nil ? "设置本机工作库" : "新建工作库")
                        .font(.largeTitle.bold())
                    Text("工作库保存硬盘目录、搜索索引和扫描历史。原始文件仍留在各自的硬盘上。")
                        .foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        Text("名称").foregroundStyle(.secondary)
                        TextField("工作库名称", text:$name)
                            .textFieldStyle(.plain).labelsHidden()
                        Text(".cclibrary").foregroundStyle(.secondary)
                    }
                    Divider()
                    HStack(spacing: 12) {
                        Text("位置").foregroundStyle(.secondary)
                        Image(systemName:"folder.fill").foregroundStyle(.cyan)
                        Text((folder.path as NSString).abbreviatingWithTildeInPath)
                            .lineLimit(1).truncationMode(.middle).help(folder.path)
                        Spacer(minLength: 4)
                        Button("选择位置…", action:chooseFolder)
                    }
                    if !sources.isEmpty && library.workspaceURL == nil {
                        Divider()
                        Toggle("迁移旧版硬盘索引和扫描历史", isOn:$migrate)
                        if shouldMigrate {
                            Picker("迁移来源", selection:$selectedSource) {
                                ForEach(sources.indices, id:\.self) { index in
                                    Text(sourceLabel(sources[index])).tag(index)
                                }
                            }
                            .help(sources[selectedSource].path)
                        }
                        Text(migrate ? "升级完成后，旧版数据仍会保留在原处。" : "将创建空白工作库，旧版数据会保留在原处。")
                            .font(.callout).foregroundStyle(.secondary).padding(.leading, 20)
                    }
                }
                .padding(18)
                .background(.background, in: RoundedRectangle(cornerRadius: 14, style:.continuous))
                .overlay(RoundedRectangle(cornerRadius:14, style:.continuous).stroke(.quaternary))
                issue
                HStack(spacing: 12) {
                    Button("打开已有工作库…") { library.chooseExistingWorkspace() }
                    Spacer()
                    if library.workspaceURL != nil {
                        Button("取消") { library.showWorkspacePicker(false) }.keyboardShortcut(.cancelAction)
                    } else if startedNew {
                        Button("返回") { startedNew = false; library.openWorkspace() }
                    }
                    Button(shouldMigrate ? "升级并打开" : "创建工作库") {
                        if let location {
                            library.openWorkspace(location, create:true, migrate:shouldMigrate,
                                                  legacySource:shouldMigrate ? sources[selectedSource] : nil)
                        }
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(location == nil)
                }.controlSize(.large)
            }
        }
        .tint(BrandVariant.accent)
        .frame(width: 520)
        .frame(minWidth: 960, maxWidth: .infinity, minHeight: 600, maxHeight: .infinity)
    }

    @ViewBuilder private var issue: some View {
        if let text = library.workspaceIssue {
            Label(text, systemImage:"exclamationmark.triangle")
                .foregroundStyle(.orange).fixedSize(horizontal:false, vertical:true)
        }
    }

    private func sourceLabel(_ url: URL) -> String {
        let label = url == IndexStorage.legacyURL ? "旧版主索引" :
            (url.lastPathComponent == "index.previous.json" ? "旧版上次备份" : "DriveShell 旧索引")
        guard let date = try? url.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate
            else { return label }
        return "\(label) · \(date.formatted(date:.numeric, time:.shortened))"
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.title = "选择工作库存放位置"
        panel.prompt = "选择位置"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false
        if folder != IndexStorage.support { panel.directoryURL = folder }
        if panel.runModal() == .OK, let result = panel.url { folder = result }
    }
}
