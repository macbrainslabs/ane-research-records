// lfm3_v060_matrix_runner.swift — cleanroom-compatible deterministic matrix runner
// for the LFM3-1.7B strict-LUT4 v0.2.0 context packages.
//
// Interface required by spi/cleanroom/cleanroom.swift:
//   <argvMode> <fixtureRoot> <matrixSpec.json> <steps>
// where argvMode is "v060-matrix@<sha256-of-matrixSpec.json>".
//
// The runner verifies the matrix spec byte hash and the frozen compiled-model bytes
// named by that spec, performs one or more fixed synthetic-input predictions for each
// context, and writes deterministic outputs under LFM3_VECTOR_DUMP_DIR. It writes no
// timestamps or wall-clock measurements into the compared dump. Variable diagnostic
// metadata may go to stdout or LFM3_RESULT_JSON, both outside the compared dump.

import CoreML
import CryptoKit
import Foundation

struct RunnerError: Error, CustomStringConvertible {
    let description: String
    init(_ s: String) { description = s }
}

func fail(_ s: String) -> Never {
    FileHandle.standardError.write(("ERROR: " + s + "\n").data(using: .utf8)!)
    exit(1)
}

func sha256Data(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

func sha256File(_ path: String) throws -> String {
    guard let fh = try? FileHandle(forReadingFrom: URL(fileURLWithPath: path)) else {
        throw RunnerError("unreadable input file: \(path)")
    }
    defer { try? fh.close() }
    var hasher = SHA256()
    while true {
        let chunk = fh.readData(ofLength: 1024 * 1024)
        if chunk.isEmpty { break }
        hasher.update(data: chunk)
    }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
}

func jsonObj(_ path: String) throws -> [String: Any] {
    guard let data = FileManager.default.contents(atPath: path),
          let obj = try? JSONSerialization.jsonObject(with: data),
          let dict = obj as? [String: Any] else {
        throw RunnerError("not a JSON object: \(path)")
    }
    return dict
}

func safeJoin(_ root: String, _ rel: String) throws -> String {
    if rel.isEmpty || rel.hasPrefix("/") || rel.split(separator: "/").contains("..") {
        throw RunnerError("unsafe relative path in matrix spec: \(rel)")
    }
    return root + "/" + rel
}

func ensureInsideFixture(root: String, path: String) throws {
    let r = URL(fileURLWithPath: root).standardized.path
    let p = URL(fileURLWithPath: path).standardized.path
    if p != r && !p.hasPrefix(r + "/") {
        throw RunnerError("fixture path escapes fixture root: \(path)")
    }
}

func writeJSONDeterministic(_ obj: [String: Any], to path: String) throws {
    guard JSONSerialization.isValidJSONObject(obj),
          let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]) else {
        throw RunnerError("cannot encode deterministic JSON for \(path)")
    }
    do { try data.write(to: URL(fileURLWithPath: path), options: .atomic) }
    catch { throw RunnerError("cannot write \(path): \(error)") }
}

func fillDeterministic(_ arr: MLMultiArray, isMask: Bool) {
    arr.withUnsafeMutableBytes { dst, _ in
        guard let base = dst.baseAddress else { return }
        if isMask {
            memset(base, 0, dst.count)
            return
        }
        let pattern: [UInt8]
        switch arr.dataType {
        case .float16:
            // IEEE-754 binary16 1.0, little endian.
            pattern = [0x00, 0x3c]
        case .float32:
            // IEEE-754 binary32 1.0, little endian.
            pattern = [0x00, 0x00, 0x80, 0x3f]
        case .float64:
            pattern = [0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xf0, 0x3f]
        case .int32:
            pattern = [0x01, 0x00, 0x00, 0x00]
        default:
            pattern = [0x01]
        }
        if pattern.count == 1 {
            memset(base, pattern[0] == 0 ? 0 : 1, dst.count)
        } else {
            let bytes = base.assumingMemoryBound(to: UInt8.self)
            for i in 0..<dst.count { bytes[i] = pattern[i % pattern.count] }
        }
    }
}

func logicalFloat32Bytes(_ arr: MLMultiArray) -> Data {
    // MLMultiArray backing stores may be aligned/padded far beyond the logical tensor.
    // Serialize only the logical row-major elements as deterministic little-endian float32.
    var out = Data()
    out.reserveCapacity(arr.count * 4)
    for i in 0..<arr.count {
        var v = arr[i].floatValue.bitPattern.littleEndian
        withUnsafeBytes(of: &v) { out.append(contentsOf: $0) }
    }
    return out
}

func finiteCount(_ arr: MLMultiArray) -> (finite: Int, nonFinite: Int) {
    var finite = 0
    var nonFinite = 0
    for i in 0..<arr.count {
        if arr[i].floatValue.isFinite { finite += 1 } else { nonFinite += 1 }
    }
    return (finite, nonFinite)
}

func computeUnitsFromEnv() -> MLComputeUnits {
    switch ProcessInfo.processInfo.environment["LFM3_COMPUTE_UNITS"] ?? "cpuAndNeuralEngine" {
    case "cpu", "cpuOnly": return .cpuOnly
    case "all": return .all
    default: return .cpuAndNeuralEngine
    }
}

func runContext(_ ctx: [String: Any], fixtureRoot: String, steps: Int, dumpRoot: String) throws -> [String: Any] {
    guard let name = ctx["name"] as? String,
          name.range(of: "^c[0-9]+$", options: .regularExpression) != nil,
          let positions = ctx["positions"] as? Int,
          let compiledRel = ctx["compiledDir"] as? String else {
        throw RunnerError("context entry missing name/positions/compiledDir")
    }
    let modelPath = try safeJoin(fixtureRoot, compiledRel)
    try ensureInsideFixture(root: fixtureRoot, path: modelPath)

    var verifiedFiles: [[String: Any]] = []
    if let files = ctx["verifyFiles"] as? [[String: Any]] {
        for ent in files {
            guard let rel = ent["path"] as? String, let want = ent["sha256"] as? String else {
                throw RunnerError("bad verifyFiles entry in context \(name)")
            }
            let p = try safeJoin(fixtureRoot, rel)
            try ensureInsideFixture(root: fixtureRoot, path: p)
            let got = try sha256File(p)
            if got != want {
                throw RunnerError("frozen input hash mismatch \(name):\(rel): got \(got) want \(want)")
            }
            verifiedFiles.append(["path": rel, "sha256": got])
        }
    }

    let cfg = MLModelConfiguration()
    cfg.computeUnits = computeUnitsFromEnv()
    let model = try MLModel(contentsOf: URL(fileURLWithPath: modelPath), configuration: cfg)
    let state = model.makeState()

    var feats: [String: MLFeatureValue] = [:]
    var inputDescriptions: [[String: Any]] = []
    for key in model.modelDescription.inputDescriptionsByName.keys.sorted() {
        guard let desc = model.modelDescription.inputDescriptionsByName[key],
              let c = desc.multiArrayConstraint else {
            throw RunnerError("\(name): non-multiarray or missing input description for \(key)")
        }
        let arr = try MLMultiArray(shape: c.shape, dataType: c.dataType)
        fillDeterministic(arr, isMask: key.lowercased().contains("mask"))
        feats[key] = MLFeatureValue(multiArray: arr)
        inputDescriptions.append([
            "name": key,
            "shape": c.shape.map { $0.intValue },
            "dataType": Int(c.dataType.rawValue),
            "fill": key.lowercased().contains("mask") ? "zero-mask" : "one-pattern"
        ])
    }
    let provider = try MLDictionaryFeatureProvider(dictionary: feats)

    var prediction: MLFeatureProvider? = nil
    for _ in 0..<max(1, steps) {
        prediction = try model.prediction(from: provider, using: state)
    }
    guard let out = prediction else { throw RunnerError("\(name): no prediction produced") }
    guard let logits = out.featureValue(for: "logits")?.multiArrayValue else {
        throw RunnerError("\(name): output logits missing or not a multiarray")
    }

    let logitsBytes = logicalFloat32Bytes(logits)
    let logitsSha = sha256Data(logitsBytes)
    let counts = finiteCount(logits)
    let outDir = dumpRoot + "/" + name
    try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
    let rawPath = outDir + "/logits.f32le"
    do { try logitsBytes.write(to: URL(fileURLWithPath: rawPath), options: .atomic) }
    catch { throw RunnerError("cannot write \(rawPath): \(error)") }

    var outputDescriptions: [[String: Any]] = []
    for outName in out.featureNames.sorted() {
        guard let arr = out.featureValue(for: outName)?.multiArrayValue else { continue }
        outputDescriptions.append([
            "name": outName,
            "shape": arr.shape.map { $0.intValue },
            "dataType": Int(arr.dataType.rawValue),
            "count": arr.count
        ])
    }

    let result: [String: Any] = [
        "schema": "macbrains.lfm3-v060-matrix-run.v1",
        "context": name,
        "positions": positions,
        "computeUnits": ProcessInfo.processInfo.environment["LFM3_COMPUTE_UNITS"] ?? "cpuAndNeuralEngine",
        "steps": max(1, steps),
        "inputCount": inputDescriptions.count,
        "inputs": inputDescriptions,
        "outputCount": outputDescriptions.count,
        "outputs": outputDescriptions,
        "verifiedFileCount": verifiedFiles.count,
        "verifiedFilesSha256": sha256Data((try? JSONSerialization.data(withJSONObject: verifiedFiles, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()),
        "logits": [
            "sha256": logitsSha,
            "bytes": logitsBytes.count,
            "serialization": "row-major float32 little-endian logical elements",
            "shape": logits.shape.map { $0.intValue },
            "dataType": Int(logits.dataType.rawValue),
            "count": logits.count,
            "finiteCount": counts.finite,
            "nonFiniteCount": counts.nonFinite
        ]
    ]
    try writeJSONDeterministic(result, to: outDir + "/result.json")
    print("CONTEXT \(name) positions=\(positions) inputs=\(inputDescriptions.count) outputs=\(outputDescriptions.count) logitsSha256=\(logitsSha) nonFinite=\(counts.nonFinite)")
    return [
        "context": name,
        "positions": positions,
        "logitsSha256": logitsSha,
        "nonFiniteCount": counts.nonFinite,
        "verifiedFileCount": verifiedFiles.count
    ]
}

// ---- main ----
let argv = CommandLine.arguments
if argv.count != 5 {
    fail("usage: lfm3_v060_matrix_runner v060-matrix@<specSha256> <fixtureRoot> <matrixSpec.json> <steps>")
}
let mode = argv[1]
let fixtureRoot = URL(fileURLWithPath: argv[2]).standardized.path
let specPath = argv[3]
let steps = Int(argv[4]) ?? 1
if steps < 1 || steps > 32 { fail("steps must be 1...32") }
if !mode.hasPrefix("v060-matrix@") || mode.count != "v060-matrix@".count + 64 {
    fail("argvMode must be v060-matrix@<64 lowercase hex sha256>")
}
let expectedSpecSha = String(mode.dropFirst("v060-matrix@".count))
if expectedSpecSha.range(of: "^[0-9a-f]{64}$", options: .regularExpression) == nil {
    fail("argvMode spec sha is not lowercase sha256 hex")
}

do {
    guard let specBytes = FileManager.default.contents(atPath: specPath) else {
        throw RunnerError("matrix spec unreadable: \(specPath)")
    }
    let specSha = sha256Data(specBytes)
    if specSha != expectedSpecSha {
        throw RunnerError("matrix spec sha mismatch: got \(specSha) want \(expectedSpecSha)")
    }
    let spec = try jsonObj(specPath)
    guard spec["schema"] as? String == "macbrains.lfm3-v060-matrix-input.v1" else {
        throw RunnerError("matrix spec schema mismatch")
    }
    guard let contexts = spec["contexts"] as? [[String: Any]], !contexts.isEmpty else {
        throw RunnerError("matrix spec has no contexts")
    }
    guard let dumpRoot = ProcessInfo.processInfo.environment["LFM3_VECTOR_DUMP_DIR"], !dumpRoot.isEmpty else {
        throw RunnerError("LFM3_VECTOR_DUMP_DIR is not set")
    }
    try FileManager.default.createDirectory(atPath: dumpRoot, withIntermediateDirectories: true)

    let started = Date()
    var summaries: [[String: Any]] = []
    for ctx in contexts {
        var summary: [String: Any] = [:]
        autoreleasepool {
            do { summary = try runContext(ctx, fixtureRoot: fixtureRoot, steps: steps, dumpRoot: dumpRoot) }
            catch { fputs("ERROR in context: \(error)\n", stderr); exit(1) }
        }
        summaries.append(summary)
    }
    let wall = Date().timeIntervalSince(started)
    print("MATRIX_COMPLETE contexts=\(summaries.count) steps=\(steps) wallSeconds=\(String(format: "%.3f", wall))")
    if let resultPath = ProcessInfo.processInfo.environment["LFM3_RESULT_JSON"] {
        let diagnostic: [String: Any] = [
            "schema": "macbrains.lfm3-v060-matrix-diagnostic.v1",
            "specSha256": specSha,
            "contexts": summaries,
            "steps": steps,
            "wallSeconds": wall,
            "note": "Diagnostic only: timing is outside the byte-compared dump and is not a counted performance measurement."
        ]
        try? JSONSerialization.data(withJSONObject: diagnostic, options: [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]).write(to: URL(fileURLWithPath: resultPath), options: .atomic)
    }
    exit(0)
} catch {
    fail(String(describing: error))
}
