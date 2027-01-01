import AppKit
import Sparkle

// MARK: - Sparkle 自动更新

/// 全局唯一的 Sparkle 更新控制器。
///
/// `SPUStandardUpdaterController` 用主 bundle + Sparkle 标准界面，
/// 按 Info.plist 里的 `SUFeedURL`（GitHub Releases 上的 appcast.xml）自动检查更新；
/// 启动时按 `SUEnableAutomaticChecks` 后台检查，用户点「检查更新」则即时弹框。
/// 强引用必须常驻，否则控制器一释放，自动更新就停了。
///
/// 另外把每一轮检查的结论写进 `~/Library/Logs/Cyan Clone Updates.log`，
/// 万一更新失败，能直接看到 Sparkle 报了什么错，而不是只有一句"更新失败"。
@MainActor
final class UpdaterController: NSObject, ObservableObject, SPUUpdaterDelegate {

    static let shared = UpdaterController()

    /// 最近一次检查的结论，显示在「关于」面板里
    @Published private(set) var lastResult: String?

    let isTrial = Bundle.main.object(forInfoDictionaryKey: "CyanCloneIsTrial") as? Bool == true
    private var sparkle: SPUStandardUpdaterController?

    private override init() {
        super.init()
        guard !isTrial else { return }
        sparkle = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: self,
            userDriverDelegate: nil
        )
    }

    /// 手动触发一次「检查更新」，弹 Sparkle 标准进度与结果框。
    func checkForUpdates() {
        sparkle?.checkForUpdates(nil)
    }

    var versionText: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }

    // MARK: - 日志

    static var logURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs", isDirectory: true)
            .appendingPathComponent("Cyan Clone Updates.log")
    }

    private func writeLog(_ text: String) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        let line = "[\(stamp)] v\(versionText)  \(text)\n"
        guard let data = line.data(using: .utf8) else { return }
        let url = Self.logURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: url)
        }
        // 只留最近 200 行，避免越写越大
        if let content = try? String(contentsOf: url, encoding: .utf8) {
            let lines = content.split(separator: "\n", omittingEmptySubsequences: false)
            if lines.count > 200 {
                let trimmed = lines.suffix(200).joined(separator: "\n")
                try? trimmed.write(to: url, atomically: true, encoding: .utf8)
            }
        }
    }

    // MARK: - SPUUpdaterDelegate

    nonisolated func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        let line = "发现新版本 \(item.displayVersionString)（build \(item.versionString)）"
        Task { @MainActor in
            self.writeLog(line)
            self.lastResult = "发现新版本 \(item.displayVersionString)"
        }
    }

    nonisolated func updaterDidNotFindUpdate(_ updater: SPUUpdater) {
        Task { @MainActor in
            self.writeLog("检查完成：已是最新版本")
            self.lastResult = "已是最新版本"
        }
    }

    nonisolated func updater(_ updater: SPUUpdater,
                             didFinishUpdateCycleFor updateCheck: SPUUpdateCheck,
                             error: Error?) {
        guard let error else { return }
        let line = "检查失败：\(Self.describe(error))"
        Task { @MainActor in
            self.writeLog(line)
            self.lastResult = "检查失败：\((error as NSError).localizedDescription)"
        }
    }

    nonisolated func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        let line = "更新中止：\(Self.describe(error))"
        Task { @MainActor in
            self.writeLog(line)
            self.lastResult = "更新中止：\((error as NSError).localizedDescription)"
        }
    }

    /// 把错误连同底层 NSError、失败 URL 一起写清楚，方便定位网络 / 签名 / 权限问题
    nonisolated static func describe(_ error: Error) -> String {
        var parts: [String] = []
        var current: NSError? = error as NSError
        var depth = 0
        while let e = current, depth < 4 {
            var piece = "\(e.domain) \(e.code)「\(e.localizedDescription)」"
            if let reason = e.userInfo[NSLocalizedFailureReasonErrorKey] as? String, !reason.isEmpty {
                piece += " 原因：\(reason)"
            }
            if let url = e.userInfo[NSURLErrorFailingURLStringErrorKey] as? String {
                piece += " URL：\(url)"
            } else if let url = e.userInfo[NSURLErrorFailingURLErrorKey] as? URL {
                piece += " URL：\(url.absoluteString)"
            }
            parts.append(piece)
            current = e.userInfo[NSUnderlyingErrorKey] as? NSError
            depth += 1
        }
        return parts.joined(separator: " ← ")
    }

    nonisolated func updater(_ updater: SPUUpdater, didDownloadUpdate item: SUAppcastItem) {
        let line = "已下载 \(item.displayVersionString)，准备安装"
        Task { @MainActor in self.writeLog(line) }
    }

    nonisolated func updater(_ updater: SPUUpdater, willInstallUpdate item: SUAppcastItem) {
        let line = "开始安装 \(item.displayVersionString)"
        Task { @MainActor in self.writeLog(line) }
    }
}
