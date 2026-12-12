import Foundation

func fail(_ message: String, _ code: Int32) -> Never {
    FileHandle.standardError.write(("comparator-copy-runner: \(message)\n").data(using: .utf8)!)
    exit(code)
}

let args = CommandLine.arguments
guard args.count >= 3 else { fail("usage: comparator_copy_runner <mode> <prepared-dump-dir> <unused-tsv> [tokens]", 64) }
let sourceDir = args[2]
let env = ProcessInfo.processInfo.environment
guard let dumpDir = env["LFM3_VECTOR_DUMP_DIR"], !dumpDir.isEmpty else { fail("LFM3_VECTOR_DUMP_DIR missing", 65) }
let fm = FileManager.default
var isDir = ObjCBool(false)
guard fm.fileExists(atPath: sourceDir, isDirectory: &isDir), isDir.boolValue else { fail("prepared dump dir missing: \(sourceDir)", 66) }
do {
    let entries = try fm.contentsOfDirectory(atPath: sourceDir).sorted()
    for entry in entries {
        if entry.hasPrefix("._") { continue }
        try fm.copyItem(atPath: sourceDir + "/" + entry, toPath: dumpDir + "/" + entry)
    }
    print("COMPARATOR_CONTROL_COPY entries=\(entries.count) source=\(sourceDir)")
} catch {
    fail("copy failed: \(error)", 67)
}
