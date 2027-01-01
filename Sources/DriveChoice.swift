import Foundation

/// 只在打开面板、索引变动或插拔硬盘时生成。输入关键字时不访问磁盘、目录树和偏好设置。
struct DriveChoice: Identifiable {
    let id: Volume.ID
    let root: ObjectIdentifier
    let title: String
    let path: String
    let isDevice: Bool
    let online: Bool
    let count: Int
    let canResume: Bool
    let rootPath: String
    private let names: [String]
    private let searchable: String
    private let hints: [(key: String, text: String)]
    private let descriptor: String
    private let serialKey: String
    private let foldedPath: String
    private(set) var clue = ""
    private(set) var distinction = ""

    init(_ volume: Volume, online: Bool, location: [String]) {
        id = volume.id
        root = ObjectIdentifier(volume.root)
        title = volume.displayName
        isDevice = volume.isDevice
        count = volume.itemCount
        self.online = online
        canResume = !location.isEmpty
        rootPath = volume.path
        path = location.reduce(volume.path) { ($0 as NSString).appendingPathComponent($1) }
        names = [title, volume.name].map(Self.fold)
        let serial = volume.deviceSerial.trimmingCharacters(in: .whitespacesAndNewlines)
        serialKey = Self.fold(serial)
        let serialHint = serial.count > 4 ? "序列号 ····\(serial.suffix(4))" : "序列号匹配"
        descriptor = [volume.deviceModel, serial.count > 4 ? "••••\(serial.suffix(4))" : ""]
            .filter { !$0.isEmpty }.joined(separator: " · ")
        let fields = [(volume.name, "原名 \(volume.name)"), (volume.deviceModel, volume.deviceModel),
                      (volume.hostVolume, "所在卷 \(volume.hostVolume)"), (volume.deviceBus, volume.deviceBus),
                      (volume.fileSystem, volume.fileSystem), (serial, serialHint)]
        hints = fields.filter { !$0.0.isEmpty }.map { (Self.fold($0.0), $0.1) }
        foldedPath = Self.fold(path)
        let visible = [names[0], foldedPath, online ? "在线" : "离线", isDevice ? "整盘" : "文件夹"]
        searchable = (visible + hints.map(\.key)).joined(separator: "\n")
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .widthInsensitive, .diacriticInsensitive],
                     locale: Locale(identifier: "en_US_POSIX"))
    }

    /// 同名同路径时才显示型号和序列号尾号。仍重复时按稳定的索引标识编号。
    static func distinguishing(_ choices: [Self]) -> [Self] {
        let groups = Dictionary(grouping: choices.indices) { [choices[$0].names[0], fold(choices[$0].rootPath)] }
        var result = choices
        for indices in groups.values where indices.count > 1 {
            let sorted = indices.sorted { choices[$0].id.uuidString < choices[$1].id.uuidString }
            let details = Dictionary(grouping: sorted) { choices[$0].descriptor }
            for (label, group) in details {
                for (ordinal, index) in group.enumerated() {
                    let number = "索引 \(ordinal + 1)"
                    result[index].distinction = label.isEmpty ? number : group.count == 1 ? label : "\(number) · \(label)"
                }
            }
        }
        return result
    }

    /// 多词同时匹配，名称完全一致时置顶，同一优先级沿用侧栏顺序。
    static func matches(_ choices: [Self], query: String) -> [Self] {
        let term = fold(query.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !term.isEmpty else { return choices }
        let words = term.split(whereSeparator: \.isWhitespace).map(String.init)
        var exact = [Self](), prefix = [Self](), partial = [Self](), other = [Self]()
        for var item in choices where words.allSatisfy({ item.searchable.contains($0) }) {
            var missing = words.filter { !item.names[0].contains($0) }
            if !item.distinction.isEmpty {
                let visible = fold(item.distinction)
                missing.removeAll { visible.contains($0) }
            }
            var clues = [String]()
            for hint in item.hints where missing.contains(where: {
                hint.key.contains($0) && (hint.key == item.names[1] || !item.foldedPath.contains($0))
            }) {
                if !item.distinction.isEmpty, hint.key == item.serialKey {
                    clues.append("序列号匹配")
                } else {
                    clues.append(hint.text)
                }
                missing.removeAll { hint.key.contains($0) }
            }
            item.clue = clues.joined(separator: " · ")
            if item.names.contains(term) { exact.append(item) }
            else if item.names.contains(where: { $0.hasPrefix(term) }) { prefix.append(item) }
            else if item.names.contains(where: { $0.contains(term) }) { partial.append(item) }
            else { other.append(item) }
        }
        return exact + prefix + partial + other
    }
}

extension LibraryStore {
    var canSwitchDrives: Bool {
        !openingIndex && !choosingWorkspace && !volumes.isEmpty && depthRequest == nil &&
            scanState == nil && removalRequest == nil
    }

    func driveChoices() -> [DriveChoice] {
        DriveChoice.distinguishing(volumes.map { volume in
            let names = volume.id == selectedVolumeID ? path.map(\.name) : lastLocationNames(for: volume)
            return DriveChoice(volume, online: isMounted(volume), location: names)
        })
    }

    func switchDrive(to choice: DriveChoice, fromRoot: Bool) {
        guard canSwitchDrives, let volume = volumes.first(where: { $0.id == choice.id }),
              ObjectIdentifier(volume.root) == choice.root else { return }
        discardSearchReturn()
        searchText = ""
        if screen == .pool { lastPoolVolumeID = volume.id }
        if fromRoot {
            openVolume(volume)
        } else {
            selectVolume(volume.id)
        }
    }
}
