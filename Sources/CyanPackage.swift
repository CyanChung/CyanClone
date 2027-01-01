import Foundation
import AppKit
import UniformTypeIdentifiers

// MARK: - .cyan 数据包
//
// 换电脑的场景：把整个索引库（多块硬盘的目录树、硬件信息、自定义名字）
// 打成一个自包含的文件，拷到另一台机器上双击就能导进来。
//
// 新版使用独立的 SQLite 数据文件。旧版 CYAN 容器使用以下结构（网络字节顺序）：
//   0..3     "CYAN"          魔数
//   4        u8              容器版本（1）
//   5        u8              载荷编码（0 = 明文 JSON，1 = zlib 压缩）
//   6..13    u64             解压后的 JSON 字节数
//   14..     载荷
// 也继续识别旧版的明文 JSON，包括直接导出的 index.json。

struct CyanPackage: Codable {
    var format: String = "cyan-library"
    var formatVersion: Int = 2
    var appVersion: String = ""
    var exportedAt: Date = Date()
    var hostName: String = ""
    var volumes: [Volume] = []

    struct Summary {
        var added: [String] = []
        var updated: [String] = []
        var keptLocal: [String] = []
        var unchanged: [String] = []
        var keptSeparate: [String] = []
        var total: Int { added.count + updated.count }

        var text: String {
            var lines: [String] = []
            if !added.isEmpty { lines.append("新增 \(added.count) 块：\(added.joined(separator: "、"))") }
            if !updated.isEmpty { lines.append("更新 \(updated.count) 块：\(updated.joined(separator: "、"))") }
            if !keptLocal.isEmpty { lines.append("本地更新，已保留：\(keptLocal.joined(separator: "、"))") }
            if !unchanged.isEmpty { lines.append("没有变化 \(unchanged.count) 块") }
            if !keptSeparate.isEmpty { lines.append("来源不一致的索引已分别保留（\(keptSeparate.joined(separator: "、"))）") }
            return lines.isEmpty ? "没有可导入的硬盘。" : lines.joined(separator: "\n")
        }
    }

    enum PackageError: LocalizedError {
        case notACyanFile
        case unsupportedVersion(Int)
        case corrupt

        var errorDescription: String? {
            switch self {
            case .notACyanFile:
                return "这不是 Cyan Clone 的数据文件。"
            case .unsupportedVersion(let v):
                return "这份数据文件来自更新的版本（容器 v\(v)），请先升级 Cyan Clone。"
            case .corrupt:
                return "数据文件已损坏，读不出里面的索引。"
            }
        }
    }

    private static let legacyMagic = Data("CYAN".utf8)
    private static let legacyContainerVersion: UInt8 = 1
    private static let codecRaw: UInt8 = 0
    private static let codecZlib: UInt8 = 1

    // MARK: 写

    static func write(_ package: CyanPackage, to url: URL, replacingExisting: Bool = true) throws -> Int {
        try CyanSQLitePackage.write(package, to: url, replacingExisting: replacingExisting)
    }

    // MARK: 读

    static func read(from url: URL) throws -> CyanPackage {
        let header = try readHeader(from: url)
        if header == CyanSQLitePackage.magic {
            return try validated(CyanSQLitePackage.read(from: url))
        }

        let data = try Data(contentsOf: url, options: .mappedIfSafe)

        if data.starts(with: legacyMagic) {
            guard data.count > 14 else { throw PackageError.corrupt }
            let version = data[4]
            guard version <= legacyContainerVersion else {
                throw PackageError.unsupportedVersion(Int(version))
            }
            guard version == legacyContainerVersion else { throw PackageError.corrupt }
            let codec = data[5]
            var length: UInt64 = 0
            _ = withUnsafeMutableBytes(of: &length) { data.copyBytes(to: $0, from: 6..<14) }
            length = UInt64(bigEndian: length)
            let payload = data.subdata(in: 14..<data.count)
            var json = payload
            if codec == codecZlib {
                guard let raw = try? (payload as NSData).decompressed(using: .zlib) as Data else {
                    throw PackageError.corrupt
                }
                json = raw
            } else if codec != codecRaw {
                throw PackageError.corrupt
            }
            guard UInt64(json.count) == length else { throw PackageError.corrupt }
            return try decodeJSON(json, wrapped: true)
        }

        return try decodeJSON(data, wrapped: false)
    }

    // 只解析一次目录树。有数据包标识时必须按数据包校验，损坏的包不能退回成普通索引。
    private enum LegacyJSON: Decodable {
        case package(CyanPackage)
        case index(LibraryFile)

        private enum Keys: CodingKey { case format, formatVersion, version, volumes }

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: Keys.self)
            if fields.contains(.format) || fields.contains(.formatVersion) {
                guard try fields.decode(String.self, forKey: .format) == "cyan-library" else {
                    throw PackageError.notACyanFile
                }
                let version = try fields.decode(Int.self, forKey: .formatVersion)
                guard version <= 2 else { throw PackageError.unsupportedVersion(version) }
                guard version > 0 else { throw PackageError.corrupt }
                self = .package(try CyanPackage(from: decoder))
            } else {
                guard fields.contains(.version), fields.contains(.volumes) else {
                    throw PackageError.notACyanFile
                }
                self = .index(try LibraryFile(from: decoder))
            }
        }
    }

    private static func decodeJSON(_ data: Data, wrapped: Bool) throws -> CyanPackage {
        let package: CyanPackage
        do {
            switch try JSONDecoder().decode(LegacyJSON.self, from: data) {
            case .package(let contents):
                package = try validated(contents)
            case .index(let file):
                guard !wrapped else { throw PackageError.corrupt }
                package = CyanPackage(formatVersion: 1, volumes: file.volumes)
            }
        } catch let error as PackageError {
            throw error
        } catch {
            throw wrapped ? PackageError.corrupt : PackageError.notACyanFile
        }
        linkParents(in: package)
        return package
    }

    // 单独迁移不经过本机索引的写入流程，也必须拒绝重复卷和无效统计。
    private static func validated(_ package: CyanPackage) throws -> CyanPackage {
        do {
            try LibraryFile(volumes: package.volumes).validate()
        } catch {
            throw PackageError.corrupt
        }
        return package
    }

    private static func readHeader(from url: URL) throws -> Data {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        return try file.read(upToCount: CyanSQLitePackage.magic.count) ?? Data()
    }

    private static func linkParents(in package: CyanPackage) {
        for volume in package.volumes {
            volume.root.linkParents()
        }
    }

    // MARK: 合并

    /// 通过索引 ID 或持久来源标识合并。路径可以被不同硬盘占用，只用于提示冲突。
    static func merge(_ package: CyanPackage, into volumes: inout [Volume]) -> Summary {
        var summary = Summary()
        for incoming in package.volumes {
            let index = volumes.firstIndex { $0.id == incoming.id && !sourcesConflict($0, incoming) }
                ?? volumes.firstIndex { local in
                    guard !sourcesConflict(local, incoming) else { return false }
                    if local.root.id == incoming.root.id { return true }
                    guard local.scope == incoming.scope, let before = local.sourceIdentity,
                          let after = incoming.sourceIdentity else { return false }
                    return before.matches(after, for: local.scope)
                }

            guard let index else {
                var separate = incoming
                let idCollision = volumes.contains { $0.id == incoming.id }
                if idCollision { separate.id = UUID() }
                let incomingPath = normalizedPath(incoming)
                if idCollision || volumes.contains(where: { normalizedPath($0) == incomingPath }) {
                    summary.keptSeparate.append(incoming.displayName)
                }
                volumes.append(separate)
                summary.added.append(incoming.displayName)
                continue
            }

            let local = volumes[index]
            let sameContent = incoming.scannedAt == local.scannedAt
                && incoming.totalBytes == local.totalBytes
                && incoming.fileCount == local.fileCount
                && incoming.folderCount == local.folderCount
            if sameContent {
                summary.unchanged.append(local.displayName)
            } else if incoming.scannedAt >= local.scannedAt {
                var merged = incoming
                if local.hasCustomName { merged.customName = local.customName }
                if merged.sourceIdentity == nil, merged.scope == local.scope,
                   normalizedPath(merged) == normalizedPath(local) {
                    merged.sourceIdentity = local.sourceIdentity
                }
                merged.id = local.id          // 沿用本地 UUID，界面上的选中状态不会错乱
                volumes[index] = merged
                summary.updated.append(merged.displayName)
            } else {
                summary.keptLocal.append(local.displayName)
            }
        }
        return summary
    }

    private static func normalizedPath(_ volume: Volume) -> String {
        URL(fileURLWithPath: volume.path).standardizedFileURL.path
    }

    private static func sourcesConflict(_ local: Volume, _ incoming: Volume) -> Bool {
        if !local.deviceSerial.isEmpty, !incoming.deviceSerial.isEmpty,
           local.deviceSerial != incoming.deviceSerial { return true }
        guard let before = local.sourceIdentity, let after = incoming.sourceIdentity else { return false }
        return before.conflicts(with: after, for: local.scope == incoming.scope ? local.scope : .device)
    }
}

// MARK: - 导入 / 导出（菜单、工具栏、双击 .cyan 都走这里）

extension LibraryStore {

    static let cyanType = UTType(exportedAs: "com.cyan.cyanclone.library", conformingTo: .data)

    var appVersionText: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    private var hostName: String {
        Host.current().localizedName ?? ProcessInfo.processInfo.hostName
    }

    /// 双击多个文件时串行导入，后一个包始终与刚保存的索引合并。
    private func enqueuePackage(_ operation: String, work: @escaping @MainActor () async throws -> Void) {
        let previous = packageTask
        pendingPackages += 1
        packageTask = Task {
            await previous?.value
            await backupTask?.value
            packageStatus = "正在\(operation)数据包…"
            defer {
                packageStatus = nil
                pendingPackages -= 1
                if pendingPackages == 0 { packageTask = nil }
            }
            do { try await work() }
            catch { errorMessage = "\(operation)失败：\(error.localizedDescription)" }
        }
    }

    // MARK: 导出

    func exportLibraryPackage() {
        guard !volumes.isEmpty else {
            errorMessage = "还没有可以导出的索引。先添加一块硬盘。"
            return
        }
        let panel = NSSavePanel()
        panel.title = "导出数据文件"
        panel.message = "一个文件带走全部索引（\(volumes.count) 块硬盘）。请用支持新版数据格式的 Cyan Clone 导入。"
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.allowsOtherFileTypes = false
        panel.allowedContentTypes = [LibraryStore.cyanType]
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        let stamp = ExportDate.fileStamp.string(from: Date())
        panel.nameFieldStringValue = "Cyan-Clone-\(stamp).cyan"

        guard panel.runModal() == .OK, var url = panel.url else { return }
        if url.pathExtension.lowercased() != "cyan" {
            url = url.appendingPathExtension("cyan")
        }

        let package = CyanPackage(appVersion: appVersionText,
                                  exportedAt: Date(),
                                  hostName: hostName,
                                  volumes: volumes)
        let destination = url
        enqueuePackage("导出") {
            let size = try await Task.detached(priority: .userInitiated) {
                try CyanPackage.write(package, to: destination)
            }.value
            let items = package.volumes.reduce(0) { $0 + $1.itemCount }
            let alert = NSAlert()
            alert.messageText = "已导出数据文件"
            alert.informativeText = """
            \(url.lastPathComponent)
            \(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)) · \
            \(package.volumes.count) 份索引 · \(Fmt.count(items)) 个项目

            在装有新版 Cyan Clone 的 Mac 上，双击这份文件即可导入。
            """
            alert.addButton(withTitle: "在访达中显示")
            alert.addButton(withTitle: "好")
            if alert.runModal() == .alertFirstButtonReturn {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
        }
    }

    // MARK: 导入

    func promptImportPackage() {
        let panel = NSOpenPanel()
        panel.title = "导入数据文件"
        panel.message = "可导入新旧两种 .cyan 数据文件，也可以选择旧版的 index.json。"
        panel.prompt = "导入"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [LibraryStore.cyanType, .json]
        if panel.runModal() == .OK, let url = panel.url {
            importLibraryPackage(from: url)
        }
    }

    func importLibraryPackage(from url: URL) {
        if openingIndex || choosingWorkspace {
            LibraryStore.pendingImport = url
            return
        }
        enqueuePackage("导入") { [self] in
            let package = try await Task.detached(priority: .userInitiated) {
                try CyanPackage.read(from: url)
            }.value
            if scanState != nil {
                packageStatus = "扫描结束后将合并数据包…"
                while scanState != nil { try await Task.sleep(for: .milliseconds(150)) }
            }
            let recovering = indexNeedsRecovery
            if recovering, !confirmIndexRecovery() { return }
            var working = volumes
            let summary = CyanPackage.merge(package, into: &working)
            if summary.total > 0 || recovering {
                packageStatus = "正在保存合并后的索引…"
                try await adoptImportedVolumes(working, allowRecovery: recovering)
            }

            let alert = NSAlert()
            if recovering {
                alert.messageText = "已恢复索引"
            } else {
                alert.messageText = summary.total > 0 ? "已导入 \(summary.total) 块硬盘" : "索引已是最新"
            }
            var lines = [summary.text]
            lines.append("")
            lines.append("来源：\(package.hostName.isEmpty ? "未知电脑" : package.hostName) · 导出于 \(ExportDate.text(package.exportedAt))")
            alert.informativeText = lines.joined(separator: "\n")
            alert.addButton(withTitle: "好")
            alert.runModal()
        }
    }
}
