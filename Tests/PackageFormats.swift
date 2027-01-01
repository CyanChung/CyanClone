// swift Tests/PackageFormats.swift "Cyan Clone Trial.app/Contents/MacOS/CyanClone"
// 所有子进程只使用隔离的临时主目录和临时文件夹。
import Foundation
import SQLite3

let executable = URL(fileURLWithPath: CommandLine.arguments[1])
let folder = FileManager.default.temporaryDirectory.appendingPathComponent("CyanFormats-\(UUID())")
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
defer { try? FileManager.default.removeItem(at: folder) }
let home = folder.appendingPathComponent("home", isDirectory:true)
let temporary = folder.appendingPathComponent("tmp", isDirectory:true)
for dir in [home,temporary] { try FileManager.default.createDirectory(at:dir, withIntermediateDirectories:false) }
func run(_ arguments: [String]) throws -> Int32 {
    let process = Process()
    process.executableURL = executable
    process.environment = ["HOME":home.path, "CFFIXED_USER_HOME":home.path, "TMPDIR":temporary.path + "/"]
    process.arguments = arguments
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    process.waitUntilExit()
    precondition(process.terminationReason == .exit)
    let leftovers = try FileManager.default.contentsOfDirectory(atPath:temporary.path)
    precondition(!leftovers.contains(where:{ $0.hasPrefix("CyanSnapshot-") }))
    return process.terminationStatus
}

let volume = #"""
{"id":"91a34204-7668-452a-b5c2-addfed51234a","name":"测试盘","path":"/Volumes/Test",
 "scannedAt":234,"fileCount":1,"totalBytes":42,
 "root":{"id":"291aec12-b348-4085-acc1-36d252579ecb","name":"测试盘","kind":"folder","total":42,
 "children":[{"id":"38ee6a3a-aaff-4690-acab-cf8c1571aba3","name":"影像.mov","kind":"file","size":42}]}}
"""#
let package = """
{"format":"cyan-library","formatVersion":1,"appVersion":"1.31","exportedAt":456,"hostName":"测试","volumes":[\(volume)]}
"""

func envelope(_ text: String, version: UInt8 = 1, compressed: Bool = false) throws -> Data {
    let payload = Data(text.utf8)
    var result = Data("CYAN".utf8) + [version, compressed ? 1 : 0]
    withUnsafeBytes(of: UInt64(payload.count).bigEndian) { result.append(contentsOf: $0) }
    result.append(compressed ? try (payload as NSData).compressed(using: .zlib) as Data : payload)
    return result
}

func check(_ name: String, _ data: Data, expectedNodes: Int32? = nil) throws {
    let input = folder.appendingPathComponent("\(name).input")
    let output = folder.appendingPathComponent("\(name).cyan")
    try data.write(to: input)
    let status = try run(["--cyan-migrate", input.path, "--out", output.path])
    let after = try Data(contentsOf: input)
    precondition(data == after, name)
    guard let expectedNodes else {
        precondition(status == 1 && !FileManager.default.fileExists(atPath: output.path), name)
        return
    }
    precondition(status == 0, name)
    var db: OpaquePointer?
    precondition(sqlite3_open_v2(output.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, name)
    defer { sqlite3_close(db) }
    var statement: OpaquePointer?
    precondition(sqlite3_prepare_v2(db, "SELECT COUNT(*), SUM(size) FROM nodes", -1, &statement, nil) == SQLITE_OK, name)
    defer { sqlite3_finalize(statement) }
    precondition(sqlite3_step(statement) == SQLITE_ROW && sqlite3_column_int(statement, 0) == expectedNodes, name)
    if expectedNodes > 0 { precondition(sqlite3_column_int(statement, 1) == 42, name) }
}

for version in [1, 2] {
    try check("index-\(version)", Data("{\"version\":\(version),\"volumes\":[\(volume)]}".utf8), expectedNodes: 2)
}
try check("empty-index", Data(#"{"version":1,"volumes":[]}"#.utf8), expectedNodes: 0)
try check("package-json", Data(package.utf8), expectedNodes: 2)
try check("raw", envelope(package), expectedNodes: 2)
try check("compressed", envelope(package, compressed: true), expectedNodes: 2)
try check("sqlite-roundtrip", Data(contentsOf: folder.appendingPathComponent("compressed.cyan")), expectedNodes: 2)

let foreign = package.replacingOccurrences(of: "cyan-library", with: "another-app")
let future = package.replacingOccurrences(of: "\"formatVersion\":1", with: "\"formatVersion\":99")
try check("invalid-stats", envelope(package.replacingOccurrences(of: "\"fileCount\":1", with: "\"fileCount\":-1")))
try check("duplicate-id", envelope(package.replacingOccurrences(of: volume, with: "\(volume),\(volume)")))
try check("empty-object", Data("{}".utf8))
try check("missing-volumes", Data(#"{"version":1}"#.utf8))
try check("future-index", Data(#"{"version":99,"volumes":[]}"#.utf8))
try check("foreign-json", Data(foreign.utf8))
try check("future-json", Data(future.utf8))
try check("missing-format", Data(#"{"formatVersion":1,"version":1,"volumes":[]}"#.utf8))
try check("missing-fields", Data(#"{"format":"cyan-library","formatVersion":1,"version":1,"volumes":[]}"#.utf8))
try check("foreign-envelope", envelope(foreign))
try check("future-envelope", envelope(future, compressed: true))
try check("wrapped-index", envelope(#"{"version":1,"volumes":[]}"#))
try check("version-zero", envelope(package, version: 0))
try check("future-version", envelope(package, version: 99))
let input = folder.appendingPathComponent("compressed.cyan")
let output = folder.appendingPathComponent("export.cyan")
let preview = try run(["--cyan-in",input.path])
precondition(preview == 0)
func catalogs() -> [String] {
    let files = FileManager.default.enumerator(atPath:home.path)?.allObjects as? [String] ?? []
    return files.filter { $0.hasSuffix(".cclibrary/index.sqlite") }
}
precondition(catalogs().isEmpty)
let commit = try run(["--cyan-in",input.path,"--commit"])
precondition(commit == 0 && catalogs().count == 1)
let export = try run(["--cyan-out",output.path])
precondition(export == 0)
try check("workspace-roundtrip", Data(contentsOf:output), expectedNodes:2)
print("Package migration checks passed")
