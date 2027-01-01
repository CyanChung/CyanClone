import Foundation
import SQLite3

/// 与 Finder 一样按名称和扩展名筛选。离线使用，不访问素材文件。
enum SearchKind: String, CaseIterable, Sendable {
    case all = "全部类型", folder = "文件夹", file = "文件", video = "视频"
    case audio = "音频", image = "图片", project = "工程文件", document = "文档"

    private static let extensions: [Self:Set<String>] = [
        .video: ["mp4","m4v","mov","qt","avi","mkv","mxf","mts","m2ts","r3d","braw","crm","mpg","mpeg",
                 "wmv","flv","webm","insv","lrf","ts","m2v","mpe","dv","3gp","mjpg","ari","h264","hevc"],
        .audio: ["wav","mp3","aif","aiff","m4a","m4b","aac","flac","caf","ogg","wma","opus","ac3","bwf","mka","mid","midi"],
        .image: ["jpg","jpeg","jpe","png","gif","bmp","heic","heif","tif","tiff","webp","svg","psd","psb","ai","eps",
                 "raw","cr2","cr3","nef","arw","dng","orf","raf","rw2","avif","exr","dpx","tga","jxl","ico"],
        .project: ["prproj","aep","aepx","fcpxml","fcpxmld","fcpproject","fcpbundle","fcpevent","drp","dra","drt",
                   "edl","aaf","aup3","logicx","c4d","blend","motn","moti","mogrt","sesx","photoslibrary"],
        .document: ["txt","pdf","rtf","rtfd","md","csv","tsv","doc","docx","dot","xls","xlsx","numbers","ppt",
                    "pptx","key","pages","json","xml","html","htm","srt","ass","vtt","lrc","odt","epub"]
    ]
    func includes(_ kind: NodeKind, name: String, ext: String) -> Bool {
        switch self {
        case .all: return true
        case .folder: return kind == .folder
        case .file: return kind == .file
        default:
            guard kind == .file else { return false }
            let suffix = ext.isEmpty ? (name as NSString).pathExtension : ext
            return Self.extensions[self]?.contains(suffix.lowercased()) == true
        }
    }
}

/// 搜索只读快照。工作线程只返回行号，命中的少量节点才进入界面对象缓存。
enum IndexSearch {
    struct Match: Sendable {
        let id: Int64
        let parentID: Int64
    }

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    /// 归一化只用来扩大候选集，最终仍由 localizedStandardContains 决定是否命中。
    private static func folded(_ name: String) -> String {
        let value = name.decomposedStringWithCompatibilityMapping
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        var result = ""
        for scalar in value.unicodeScalars {
            guard scalar.value != 0, !scalar.properties.isDefaultIgnorableCodePoint else { continue }
            switch scalar.properties.generalCategory {
            case .nonspacingMark, .spacingMark, .enclosingMark: continue
            default: result.unicodeScalars.append(scalar == "ı" ? "i" : scalar)
            }
        }
        return result
    }

    /// 在字符间加分隔符，令「|采|」和「采|访」都恰好是三元组，单字、双字也能查索引。
    /// FTS 只存倒排表，不复制名称、位置和词频。原名中即使有分隔符，复核也会排除误命中。
    private static func key(_ name: String) -> String {
        var result = "|"
        for scalar in folded(name).unicodeScalars {
            result.unicodeScalars.append(scalar)
            result.unicodeScalars.append("|")
        }
        return result
    }

    private static func expression(_ query: String) -> String? {
        func quoted(_ token: String) -> String {
            "\"" + token.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        let chars = folded(query).unicodeScalars
        guard let first = chars.first else { return nil }
        if chars.count == 1 { return quoted("|\(first)|") }
        var tokens: [String] = []
        var previous = first
        for next in chars.dropFirst() {
            let token = quoted("\(previous)|\(next)")
            if !tokens.contains(token) { tokens.append(token) }
            if tokens.count == 16 { break }  // 限制 MATCH 的复杂度，完整长词在复核时处理
            previous = next
        }
        return tokens.joined(separator: " AND ")
    }

    /// 只在新快照的事务中构建一次，扫描未完成或失败时不影响上一份可用快照。
    static func build(_ db: OpaquePointer) throws {
        func failure() -> StoreFailure { .sql(String(cString: sqlite3_errmsg(db))) }
        let code = sqlite3_create_function_v2(db, "cyan_name_key", 1, SQLITE_UTF8 | SQLITE_DETERMINISTIC,
                                              nil, { context, _, args in
            guard let arg = args?[0], let text = sqlite3_value_text(arg) else {
                sqlite3_result_error_code(context, SQLITE_CORRUPT)
                return
            }
            if Task.isCancelled {
                sqlite3_result_error_code(context, SQLITE_INTERRUPT)
                return
            }
            autoreleasepool {
                let bytes = UnsafeBufferPointer(start: text, count: Int(sqlite3_value_bytes(arg)))
                let value = IndexSearch.key(String(decoding: bytes, as: UTF8.self))
                sqlite3_result_text(context, value, -1, IndexSearch.transient)
            }
        }, nil, nil, nil)
        guard code == SQLITE_OK else { throw failure() }
        defer { sqlite3_create_function_v2(db, "cyan_name_key", 1, SQLITE_UTF8, nil, nil, nil, nil, nil) }
        let sql = """
            CREATE VIRTUAL TABLE name_search USING fts5(
                tokens, content='', detail=none, columnsize=0, tokenize='trigram case_sensitive 1'
            );
            INSERT INTO name_search(rowid, tokens)
                SELECT id, cyan_name_key(name) FROM nodes WHERE id > 1 ORDER BY id;
            """
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw failure() }
    }

    static func matches(in snapshot: DiskSnapshot, query: String, limit: Int,
                        after: Int64 = 1, kind: SearchKind = .all) throws -> [Match] {
        guard limit > 0 else { return [] }
        try Task.checkCancellation()
        let db = try StoreDB(snapshot.url)
        sqlite3_progress_handler(db.db, 512, { _ in Task.isCancelled ? 1 : 0 }, nil)
        let rows: StoreRows
        let kindClause: String
        switch kind {
        case .all: kindClause = ""
        case .folder: kindClause = "AND n.kind='folder'"
        default: kindClause = "AND n.kind='file'"
        }
        if let terms = expression(query) {
            // 强制先走倒排表，再按节点主键读原名。按先序行号输出，保持原有搜索顺序。
            rows = try db.query("""
                SELECT f.rowid, n.parent_id, n.name, n.file_ext FROM name_search AS f
                CROSS JOIN nodes AS n ON n.id = f.rowid
                WHERE f.rowid > ? AND name_search MATCH ? \(kindClause) ORDER BY f.rowid
                """, [after])
            guard sqlite3_bind_text(rows.stmt, 2, terms, -1, transient) == SQLITE_OK else { throw db.error() }
        } else {
            // 只有组合音标或不可见字符时，归一化后无词可查，仍按原始规则匹配。
            rows = try db.query("SELECT id, parent_id, name, file_ext FROM nodes n WHERE id > ? \(kindClause) ORDER BY id", [after])
        }
        var matches: [Match] = []
        while matches.count < limit {
            try Task.checkCancellation()
            guard try rows.next() else { break }
            let name = try rows.text(2)
            if kind != .all && kind != .folder && kind != .file,
               !kind.includes(.file, name:name, ext:try rows.text(3)) { continue }
            if name.localizedStandardContains(query) {
                matches.append(Match(id: try rows.integer(0), parentID: try rows.integer(1)))
            }
        }
        return matches
    }
}
